# 0083. Launch asks to stop a writing's chat

Status: Accepted, 2026-11-29. Mac c9205c3f..e5629696 (c9205c3f, the strip in
976cf490, then review rounds 2e5550b9, a28a3d6a, 426b6701 and e5629696):
`DevotionalAgentWorkspaceView.stopChatsThenLaunch`, `AgentTerminalChatStop`
in `AgentTerminalSessionSupport.swift`, `KeptAgentChats.kept`/`holdQueues`,
`NativeAgentChatModel.send`, and `AgentCLIProcessRunner.cancel`/`stop`. Held by
`AgentTerminalChatStopTests`, `AgentTerminalHoldsTests` and
`AgentRunnerStopsOnceTests` and `AgentTerminalPendingLaunchesTests`.

## Context

A writing's Terminal doesn't open while a chat is at work in that writing:
the chat could change the writing's settings between Lamp's launch check and
the Terminal reading them (`0038`). Launch said so in `errorMessage`, which is
drawn inside the setup, below its sections. In Terminal mode nobody was looking
there, so Launch appeared to do nothing. Stop didn't help much either. Each
Stop ended one reply, and the next waiting message started at once, so the
owner had to click Stop until the queue was empty before Launch would work.

## Decision

When Launch finds a chat at work, it asks: "A chat is replying in this
writing", with **Stop Chat and Open Terminal** and **Cancel**. On confirm,
every chat in that writing, and no other writing's, is stopped through
`cancel()`, the path Stop takes, so a writing turn still ends with what it
wrote collected. The writing is checked every 50 ms for up to 10 s. When it
is quiet the launch goes on through every check it makes, including the
`turnsBegun` recheck before the hand-over, which is unchanged. If the 10 s run
out, the launch doesn't go ahead, and Lamp says so. The 10 s is measured on
a monotonic clock (`ContinuousClock`), so changing the wall clock can't
stretch it or cut it short.

A launch the person walks away from doesn't open. Each launch carries a
ticket from `AgentTerminalPendingLaunches`. Leaving Terminal mode, closing the
pane, or starting a newer launch voids it. When Launch stops to ask about a
chat at work, the question carries the launch's own ticket. The answer
resumes that ticket and never begins a new one (`resume`). So switching to
Chat while the question is up, in this window or another through the shared
mode picker, voids the answer too: it holds nothing, stops nothing and opens
nothing, and leaving Terminal mode also dismisses the question (round 4). The stop's polling asks before
every hold, including the first, and stops holding and stopping once the
ticket is void. The launch checks its ticket again after reading the settings
and at the hand-over. Without this, a launch confirmed and then left for Chat
would start its CLI unseen beneath the chat, and a hidden Claude Terminal holds
the chats. Queues already held stay held, and the chat shows the held card.
Stops already sent finish on their own.

Two review rounds found bugs in the first guards, one case at a time: a
second Stop, and queue holds missed because of timing. They are replaced by
three invariants. Each is held where every caller passes, not only on the
launch's path.

**A. A run is never asked to stop twice, whoever asked first.** Codex and
Antigravity are stopped first with the protocol's interrupt, then a two-second
grace for the provider to save the session the Terminal resumes, and only then
the process. A second `cancel()` used to send SIGTERM at once. Now, in
`AgentCLIProcessRunner`, a second ask while an interrupt is in flight asks
nothing more, and `stop(process)` acts once per process. A stop counts only
once a signal went (`AgentSpawnedProcess.terminate` says whether there was a
group to signal). A Stop that lands after the run's last check but before the
process starts has nothing to signal. It isn't counted, so the check after
the start still sends the real SIGTERM (round 3). This covers Stop
pressed twice, another window stopping the same reply, and the launch. The
launch also cancels each of its own runs (chat plus turn) once.

**B. A held queue is checked at the send by the message's membership in the
queue, not by which message is reserved.** `send` refuses a message whose id
is in the chat's queue while the queue is held. The message goes back to
waiting for the person's Send. A phone's turn has an id of its own, never a
queue id, so the phone is unaffected. A phone's turn completing in the same
chat clears another message's reservation, which is why the reservation
can't be the test. `holdQueues` holds any chat with messages queued, reserved
or not.

**C. On confirm, the queues are held first, unconditionally, then stopped.**
Once the launch is confirmed and still wanted, `AgentTerminalChatStop.stop`
calls `hold` before it checks whether anything
is busy, then after every step, so every cancel follows a hold.
`KeptAgentChats.holdQueues` reaches chats that aren't loaded through their
queue on disk. A reply that ended while the person was being asked, with no
pane to drain its queue, still has its waiting messages held.

The editor sync at the hand-over reads the editor's live text
(`editorWriting()`), not the `draftMarkdown` the launch task captured at the
click.

Every message from Launch, this one included, now appears in the Terminal's
place (`launchMessage`): under the Launch button, or in the status strip over
a running session for a Restart.

## Consequences

- A chat stopped this way reads "That reply was stopped", and its waiting
  messages stay held until the person sends. For a Codex or OpenCode Terminal,
  which doesn't hold the chats itself, those messages also wait for the
  person's Send.
- While the stop is in progress the Launch buttons are disabled, and the
  placeholder says "Stopping the chat in this writing…".

## Edge cases left

- **A recap relaunch while the pane shows Chat.** Trigger: a Codex or
  OpenCode Terminal kept alive under the chat exits within seconds because
  its resumed session is gone, and `terminalDidExit` relaunches from a recap.
  Impact: the new Terminal opens beneath the chat. Why it stays: it predates
  this change and isn't on the Launch path. That relaunch begins its own
  ticket. Fixing it means deciding what a recap relaunch should do in Chat
  mode, which is a separate question.
- **Queues held by a launch that is then abandoned stay held.** Trigger:
  confirm, then go back to Chat or close the pane before the Terminal opens.
  Impact: the waiting messages need the person's "Send Them". Why it stays:
  holding them is what the person agreed to. Letting them go by themselves
  could send them while a Terminal is opening elsewhere. The chat shows the
  held card, so nothing waits unseen.
- **For a Codex or OpenCode Terminal, held messages also wait for Send.**
  Trigger: confirming the stop for a provider whose Terminal doesn't hold
  chats. Impact: the messages don't go when the Terminal opens, or after it.
  Why it stays: it is the same agreement, and the held card says so.
- **A second Stop no longer escalates.** Trigger: Stop pressed again during the
  two-second interrupt grace. Impact: nothing more happens until the grace
  ends; then the process is stopped, and killed 5 s later. Why it stays: a
  second SIGTERM is what lost the session save, and the stop is still
  bounded at about 7 s.
- **A provider that outlasts the wait.** Trigger: a run whose processes
  aren't gone within 10 s. Impact: the launch says the chat hasn't stopped
  yet, and Launch can be pressed again. Why it stays: the bound is the point.
  The stop already sent goes on by itself.
- **The pre-start race is tested through `stop` directly.** Trigger: a Stop
  that lands between the run's last check and the process starting.
  Impact on tests only: the interleaving inside `run` lasts microseconds and
  has no hook, so the test calls `stop` on an unstarted process and then on
  the started one. Why it stays: a test hook in the runner costs more than
  it proves.
- **The monotonic clock default has no mutation test.** The tests inject the
  clock, so the default's type is the fix. Why it stays: a test can't move a
  real wall clock.
- **A chat stopped this way reads "That reply was stopped",** Stop's own
  wording, not a reason from Lamp. Why it stays: it goes through Stop on
  purpose, and Lamp's reason path is private to the chat.

## Rejected

- **Opening the Terminal beside the running chat.** This is the race `0038`
  closes.
- **Stopping every chat Lamp keeps** (`stopEveryReply`, which is for quitting).
  It would also stop reader chats and other writings' chats that have nothing
  to do with this Terminal.
- **Stopping once and waiting.** A turn that was being prepared starts after
  the stop and runs on through the wait.
- **Cancelling everything running on every step.** That is the same as pressing
  Stop twice, which killed a Codex or Antigravity process before it could save.
- **Measuring the wait on `Date`.** The wall clock can move during the 10 s.
- **Guarding each case found in review** (a dedupe set only in the launch, a
  hold keyed to the current reservation, a hold only when something was
  running). Each missed a timing or another caller. The invariants above
  replaced them in round 2.
- **Ending a Terminal from the chat without asking.** In the other direction,
  the chat already explains the hold and offers End Terminal Session. Send is
  disabled while a Claude Terminal holds the writing, so nothing waits silently.
