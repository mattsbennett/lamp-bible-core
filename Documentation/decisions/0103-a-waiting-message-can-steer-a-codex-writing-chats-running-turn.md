# 0103. A waiting message can steer a Codex writing chat's running turn

Status: Accepted, 2026-11-30, release 2 (Mac 6655afc6..e39ed31a on main, on 32debdf4; commits listed under "History" below). Built
(`lamp-bible-macos`: `AgentChatSteering.Way` and `way`, `AgentChatSteerLedger`,
`AgentChatSessionContinuity`, `AgentChatFileNames`, `AgentCodexRun.steer`, the
runner's `steeringHandle`, `onSteeringReady` and its one gate, the chat model's
`steerWay`, `steeringReady`, `beginSteer`, `steer`, `missSteer` and
`steerIDs`, and `AgentRemoteHost.followerMessages`); held by
`AgentCodexRunnerTests`, `AgentChatSteerWayTests`, `AgentChatSteerTurnTests`,
`AgentChatSteeringTests`, `AgentChatControlRenderTests`,
`AgentChatTranscriptTests` and the conversation sync tests. Follows 0086 (full
access and Stop and Send, release 1), whose rules stand. The owner asked on
2026-11-29: "Ability to submit steering prompts. Currently my messages wait in
chat with no way to steer with them." Planned by Fable
(`ChatAccessSteeringPlan-rev1.md`, release 2; revised as
`ChatSteeringPlan-rev2.md` after four Codex review rounds). Codex's behaviour
was observed with codex-cli 0.170.0 in a real-Codex probe, 2026-11-30
(`scratchpad/steer-probe/`: `steer_probe.py`, logs `p1.log` to `p3.log`).

## Context

Release 1 gave every waiting message one button while a reply runs, **Stop and
Send**: the reply is stopped and the message goes first. A Codex writing chat
can do better. It runs `codex app-server`, whose `turn/steer` request adds input
to the running turn (`threadId`, `expectedTurnId`, `input`, and an optional
`clientUserMessageId`; the answer is the turn's id, and no new turn starts).

What the probe saw, over three real turns:

- The answer to `turn/steer` comes 1 to 4 ms after it is sent. The steer's
  `userMessage` item, carrying the `clientUserMessageId`, follows about 40 to
  50 ms later, after the person's `userPromptSubmit` hooks, and always before
  `turn/completed`.
- A steer is acted on in its own turn, even one sent during the stop hooks,
  about 20 ms before the end: Codex makes another model call in the same turn,
  and nothing is left for a later one.
- A steer after `turn/completed` is refused (-32600, "no active turn to
  steer"); one naming the wrong turn is refused too (-32600, "expected active
  turn id … but found …").
- No steer was answered and then left unread.

Two earlier builds drew the same three classes of finding round after round: a
steer's timing against the turn's end and Stop; a persisted record of sent
steers that every place a transcript was taken in had to keep in step; and a
paired device reading a steer as a new turn. Each traced to a mechanism no plan
had asked for or nobody had verified. The second revision cut two of them, the
settle window and the persisted list, and added one rule for devices. This
record is the design after those cuts.

## Decision

**Steer, in a Codex writing chat only.** A waiting message's button reads
**Steer** for a turn a Codex writing chat's Mac started, once the turn can take
it; everywhere else it is Stop and Send, as in release 1
(`AgentChatSteering.way`):

- Claude, Antigravity and OpenCode run one process a turn with nothing
  documented to take more input as Lamp runs them, and a Codex reader chat
  runs `codex exec`, which has no input channel.
- A turn a paired device started is not steered from the Mac.
- A full-access turn whose grant has ended reads Stop and Send. Under 0086 a
  grant ends with Turn Off, which stops the turn, or when the chat takes in
  another conversation, which no longer happens while a turn runs (below), so
  this is a guard rather than a path.
- A turn sent in a conversation the chat no longer shows (another Mac's newer
  replacement won the turn's first save, and the turn runs on in its own)
  reads Stop and Send: a message waiting in the conversation shown was never
  written to that turn's.
- A turn Codex has not yet named reads Stop and Send. The runner tells the chat
  when the turn can take a steer (`onSteeringReady`, published as
  `steeringReady`): once Codex has named its thread and turn, and no longer
  once Stop or the turn's end comes, told in order under the runner's lock. A
  Steer pressed as the turn can no longer take it is a missed steer, and the
  message goes first. The click does what the button showed, so it is never a
  Stop.

Both buttons are offered under the same conditions (`AgentChatSteering.isOffered`):
a reply running and not stopping, no quit, the AI switch on, no Terminal
holding the writing, the message belonging to the chat's conversation, no other
message being sent, and a pane that could send it.

**One gate, in the runner.** A steer is made in three steps.

1. **Reserved.** The message shows as "Sending…" in every pane, and nothing
   else takes it. The running turn's own steering handle is read now, before
   anything waits, and the model keeps only that handle and the reservation's
   token. A steer settles or releases only the reservation it took.
2. **Prepared.** The prompt is made as any message's is (`preparePrompt`).
   Then the model asks again: the reservation is still its own, the reply still
   runs, and the button would still be Steer.
3. **Written, or not.** The handle encodes the `turn/steer` request first,
   outside every lock, for the turn Codex named. Then, under the writer's lock
   the card's answers take, and inside a small gate that Stop takes too as it
   records itself (`steerGate`), it checks that Stop has not been pressed, that
   the turn is still open and still the one encoded for, and marks the steer
   written in the turn's ledger (`AgentChatSteerLedger`: written, accepted,
   missed): the claim. A Stop either comes before the claim, and nothing is
   written, or after it, and the steer is written and then interrupted; it
   can't come between the check and the claim. The write itself happens
   outside the gate, so Stop on the main thread never waits on a pipe.
   A steer Codex refuses outright while the turn runs (an input too long)
   leaves no mark in the ledger, so the same message, changed, can steer
   again.

A handle is its turn's alone. Used after its turn ended, it is refused there,
never handed to a turn begun since on the same runner.

**Taken or missed, by the turn's end.** Codex's answer (the turn's id) means
taken, and so does the steer's own `userMessage` item, if it comes first: one
whose `clientId` is a steer written and not yet settled, and whose `turnId` is
this turn's. Either settles the steer, once, and an answer after the item is
the runner's to drop. The probe found the answer within milliseconds of the
request, the item about 40 to 50 ms later and always before the turn's end,
and the steer acted on in its turn. When the item comes is observed on
codex-cli 0.170.0, not documented: only the field is in the schema. A refusal, an
unwritten steer, or one still unanswered when Codex says the turn has completed
means missed: the message goes back to waiting, first, since it is the next
thing the person asked, and is sent as the next turn. Nothing is read past
`turn/completed`: a steer unanswered by then was not acted on in that turn, and
recording it as said would drop the instruction.

**A steer is part of its turn, and the turn is saved at its end.** A taken
steer is said inside the running turn, in memory, under its own id, before the
reply still arriving, and leaves the queue at once. Nothing is saved while a
turn runs, as in release 1: the end's save writes the steer with the reply,
merged with what is on disk, and a steer taken in the turn's last moment (its
answer read before `turn/completed`, its taking not yet recorded) is recorded
then and leaves the queue too. The chat's conversation and turns don't change
while the turn runs, so a paired device still names the running turn and its
answers to approvals are taken. At the turn's end the merge decides, as 0086
says: if another Mac's newer conversation wins, the turn, its steer and its
reply go with the old conversation, never into the new one.

**Whether the session survives is decided once, at the turn's end, by a pure
function** (`AgentChatSessionContinuity.survives`).

- **What is compared:** at launch the chat notes the conversation, the message
  ids and the removed turns it holds, and through the turn the messages the
  turn itself adds (its question, its steers, its reply). At the end, the
  transcript being saved, merged with what is on disk, must hold exactly the
  same message ids less the turn's additions, and the same removals. Otherwise
  the session is dropped and the next message carries on from a recap.
- **What it covers:** another Mac's turn or undo merged in at the turn's first
  save or at its end.
- **Whose session:** only the finishing turn's own session is judged, the one
  the merged transcript keeps from this run. A session the merge took from the
  copy on disk is another Mac's and is kept, whether that copy is another
  conversation that won the merge or the same conversation carried on there
  from the saved question.
- **Memory too:** the live session is dropped as well, even if that last write
  fails, and it stays dropped: a copy on disk that still names it, in the same
  conversation, doesn't bring it back when the chat reloads.
- **Resuming:** whether a Codex session was missing is told by the app
  server's answer to `thread/resume`, never by the turn's output, where the
  words could be a message said in the turn, a steer among them.

**A paired device is never told a steer.** `AgentRemoteHost.followerMessages`
leaves out every steer (a user message said inside a turn its own question
began, `steerIDs`), running or not. A device reads every user message as a
question. Told a steer, it made up a turn for it, filed the reply under it,
and dropped the real turn's approval notice. Now it sees the question, its
reply and the turn's end. While a turn runs, a device is also told the
conversation only up to that turn's question, so a newer turn from another Mac
merged in meanwhile can't move the running turn under an approval it is
answering.

**One steps row a turn.** A turn's tools are drawn as one row under the
question that began it. A steer is a user message in the same turn, and drawing
a row under it as well gave two rows one identity.

**The queue's file is never a transcript, by its name.**
`AgentChatFileNames.isTranscript` refuses `native-chat-queue-`, and everything
that lists transcripts asks it:

- sync's export and import of conversations;
- the reader chats' lists;
- the chat history, which used to date a writing by its queue file.

It lives where `lamp-mcp`, which reads transcripts without the chat stores, is
built with it too. A queue with nothing in it decodes as an empty transcript,
and without the rule would travel as one and replace another Mac's queue.

## What follows

- A message in a Codex writing chat can change a deck while it is being built,
  without losing what the turn has done.
- The queue row draws Steer or Stop and Send, rendered at 320, 420 and 720
  points; a message being steered shows "Sending…" in every pane until Codex
  takes it.
- `AgentCLIProcessResult.acceptedSteers` carries the steers Codex took, by
  message id, so the turn's end can record one whose answer was read before
  `turn/completed` but whose model work ran after.

### Recorded edge cases

- **A lost session after a quit**: one judged lost at a turn's end whose
  save then failed stays lost for that chat's life in memory; if Lamp quits
  first, the copy on disk still names it, and the next launch resumes it.

- **A Stop just after a steer's claim**: the steer is written, then
  interrupted. Card answers share the same moment.
- **The untested 3 ms**: the probe saw steers acted on up to about 20 ms
  before the turn's end; the moment between the stop hooks and
  `turn/completed`, about 3 ms, was not reached. A steer answered there may
  sit in Codex's thread and, missed by Lamp, also arrive as the next question.
- **A `userPromptSubmit` hook that blocks the prompt**: Codex answers the steer
  (the receipt) but its item never follows, and the steer is not acted on,
  though recorded as said.
- **A hard crash mid-turn loses the steer's words from Lamp.** Codex has
  them. The turn's reply and steps are lost the same way. This is designed
  (Fable's round 6 ruling), not missed: the two ways to keep it each cost
  more, and are rejected below (a list of sent steers, review rounds 2 to 4;
  a steer reserved until a save recorded it, round 6).
- **If the turn's end can't save, and Lamp quits before a later save
  succeeds, the steer is lost with the reply**, for the same reasons. Where the queue's file can't
  be written either (a read-only folder), the steer is still waiting there on
  the next launch, and is sent again.
- **The running turn undone elsewhere** stays on screen and on a device until
  it ends; its end takes the undo in, its reply and steer with it.
- **A paired device isn't shown a steer**, in the conversation or in its chat
  list's preview: the reply reads there as answering the question alone.
- **Stop during a steer's preparation** sends the message back to waiting,
  first; Stop and Send is not run for it.

## Rejected

- **Steering for Claude, Antigravity or OpenCode**: no documented interface
  takes more input into a running turn as Lamp runs them.
- **A settle window after `turn/completed`** for late answers to steers: if an
  answer can follow the turn's end, the turn ended without acting on the steer,
  and recording it as said drops the instruction; if it can't, the window is
  dead code. The probe found answers within milliseconds and steers acted on in
  their turn.
- **A persisted list of sent steers**, kept beside the waiting messages until
  the transcript held them (review rounds 2 to 4): every place a transcript is
  taken in had to keep it in step, and each round found a place that didn't.
- **A steer reserved until a save recorded it**, with a save during the turn
  that the chat didn't adopt (round 6): every provider's sending, loading and
  queue then had to tell an unadopted file and a held entry apart. A steer is
  part of its turn instead, saved when the turn is; what that costs is above,
  under the edges.
- **The `userMessage` item as the only receipt**: it follows the answer in the
  probe; it counts as well as the answer, not instead of it.
- **Telling a device a steer** as a reply under its turn, or refusing to steer
  a followed chat: the first still drops the device's approval notice, the
  second makes a button depend on a phone's connection. A turn-aware device
  protocol is the way to show steers there, as its own change.
- **An `offered` state in the ledger**, or the model tracking the turn a steer
  is for: the gate decides once as it writes, and the turn's own handle, read
  before anything waits, can only reach that turn.
- **Judging the session at each save**: a save that merged nothing could not
  tell that an earlier one had. One judgement at the end, from launch, is
  complete.
- **Making `turn/completed` final against Stop**: it would change every Codex
  writing turn, and belongs in a record of its own.

## History

Branch `chat-steer-r2`, on Mac origin/main 32debdf4:

- 6655afc6: steering, as first built.
- f53229cb and 226927c0: Codex review rounds 1 and 2.
- 3fdab846: test fakes held by the test, not a clock.
- b1c7e307: round 3.
- e2c64e48: a device is never told a steer.
- 9cef477d: the rev2 cuts, the settle window and the persisted list of sent
  steers.
- b14e8cf5: Codex round 5, on the redesign, found none of the three classes:
  the steer's save known as the chat's own write.
- 4bcc2b8b: round 6. The mid-run save is cut, a steer's `userMessage` item
  counts as taking it, and a device's chat-list preview is of the
  conversation it is told.

- 32a10502: round 7 (base e302f63a): Stop and a steer's claim serialised, a session
  the merge took from another Mac's copy kept, and a refused steer able to
  steer again. Two findings were not defects, and are recorded so they stay
  settled:
  - an accepted steer lost from Lamp on a crash or a failed end save is the
    designed edge above, with its two rejected alternatives;
  - a successful answer after `turn/completed`, with no item first, is missed
    and sent again: the probe saw the answer within milliseconds and the item
    before the turn's end every time, even for a steer sent during the stop
    hooks; the settle window that would cover it was cut in rev2 for cause;
    what is left is the untested 3 ms above. The runner test that answers
    after the turn's end tests that missed path on purpose.

- e39ed31a: round 8 (base 0795d5c3), three rare findings: Steer offered only for a
  turn of the conversation shown; the missing-session retry told by
  `thread/resume`'s own error; a lost session not restored by a reload. None
  loses data or changes the design, so the review loop closes here.

Codex reviewed rounds 1 to 8.
