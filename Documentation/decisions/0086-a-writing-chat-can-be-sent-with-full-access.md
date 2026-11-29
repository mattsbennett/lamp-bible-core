# 0086. A writing chat can be sent with full access, and ending it stops the reply

Status: Accepted, 2026-11-29, release 1: Mac 8962d060..7dc4b77f, on
4b326418 (the gate below passed). Built in commits 8962d060 (full access)
through 7dc4b77f; the series carries four approaches it later
took out (the sync-replacement checks, and a send without a pane), each
reverted in the series itself. Built (`lamp-bible-macos`: `AgentChatAccess`,
`AgentChatAccessRule`, `AgentChatFullAccess`, `AgentChatFullAccessStrip`,
`AgentChatTranscript.Event.fullAccess`, the `access` of
`AgentChatLaunchArguments.make`, `AgentCodexRun.open` and `AgentACPRun.decide`,
the chat model's `endFullAccess`, and Stop and Send (`AgentChatSteering`,
`AgentChatQueue.sendFirst`, `AgentChatTranscriptStore.read`); held by
`AgentChatAccessTests`,
`AgentChatAccessModelTests`, `AgentChatFullAccessTurnTests`,
`AgentACPCommandRunnerTests`, `AgentCodexRunnerTests`,
`AgentChatSteeringTests` and `AgentChatStopAndSendTests`). Reviewed by Codex
over eleven rounds, four on the first build and seven on this release. The owner asked for both on 2026-11-29: "Allow all
permissions mode … give agents full reign for tasks like that in chat mode",
and "Ability to submit steering prompts. Currently my messages wait in chat
with no way to steer with them." Planned by Fable (`ChatAccessSteeringPlan.md`,
revised as `ChatAccessSteeringPlan-rev1.md` after four Codex review rounds);
the CLI facts were checked against claude 2.1.332, codex-cli 0.170.0 and
opencode 2.0.32. This is release 1; native steering is release 2, with a
record of its own.

## Context

A writing chat edits its own workspace and asks before anything else: Claude
through Lamp's permission hook (0038), Codex by leaving its sandbox only on the
card (0028), Antigravity by Lamp answering each permission request (0039),
OpenCode by its own default policy. Building a deck asks for many tools in a
row, each waiting on the card. And a message written while a reply runs could
only wait for it to end.

The first build kept a reply's access apart from the setting, and wrote the
transcript's mark from what each provider reported. Four review rounds kept
finding the same classes in it: the access read in several places and drifting
from what the turn launched with; a steer's timing against the turn's end and
Stop; a session left valid after synced turns merged in mid-run; the mark
asserting provider facts Lamp couldn't check; and paired devices reading a
mid-turn message as a new turn. Three of the five exist only because of native
steering. This release is the plan's revision: one decision, ending it stops
the turn, the mark says what Lamp asked, and Stop and Send for every provider.

## Decision

**Full access, for writing chats, per chat, off by default, in memory only.**

- **Writing chats only.** A reader chat's launch arguments are the same, byte
  for byte, whatever the access says, for all four providers; `AgentChatAccessRule`
  returns standard for any reader mode, any folder that is not a writing's
  workspace by its path, and any turn a paired device started (`send`'s
  origin; `AgentRemoteHost.run` passes `.device`).
- **Per chat, in memory only**, keyed by provider, workspace and conversation,
  as Allow for This Chat is (0044), and **it ends where that ends**: at New
  Chat, when the chat takes in another conversation (in its own saves and
  reloads, never because a file changed), and at a quit. Turned on before the
  first message, it carries over to the conversation that message names. A
  chat saved before conversations had ids keeps none, and its grant is held,
  as Allow for This Chat's is, under the name 0044 gives it in memory. Never written: the
  chat's own files live in the workspace's `.lamp/`, which the agent can write.
- **The confirmation grants the chat it asked about.** Turning it on asks
  first; a chat the model has replaced while the question is up (New Chat in
  another window, another Mac's conversation taken in) is refused, and the
  question goes.
- **One decision per turn, at `send`.** Made synchronously, right after a
  pre-first-message grant is carried to the new conversation, and constant for
  the run and its retry, Antigravity's included. Nothing after it reads the
  grant.
- **Turn Off stops the turn; the transcript never does.** Turn Off ends the
  grant (`endFullAccess`) and cancels a running turn sent with it under that
  grant, as Stop cancels it, so a writing turn is still collected and its
  process group still ended. Nothing written to the chat's file stops a turn
  in flight: at the turn's end the merge decides, as for every turn. If the
  turn's conversation wins, it is the chat and its grant stands; if another
  wins, the chat takes it in and the grant goes. While such a reply runs, the button reads **Turn
  Off and Stop**, and after it the strip says the reply is **stopping** until
  it has ended. Turn Off while the turn is still being prepared stops it before
  launch.
- **The mark says what Lamp asked.** A `fullAccess` event is recorded at the
  decision, beside the question, in the turn's first save, drawn as **"Sent
  with full access on"**. A Lamp that has no name for the kind keeps it, as any
  kind is kept, and draws nothing. **One check, after the first save**: a turn
  launches with full access only if the save holds its question and mark and
  the chat still holds the conversation the turn was decided in. A failed
  save, a merge another Mac's copy won, and an undo from it that took the
  question out all fail it, and nothing launches; the turn is taken back and
  said, and the message is left to send again, in the field (and kept on the
  chat, for a pane opened again) or the queue, but in one of them only, so it
  is never sent twice. A standard turn goes on as before.
- **Claude, Codex and Antigravity only.** OpenCode isn't offered it (see
  Rejected).
- **Per provider, documented interfaces only:**
  - Claude: `--permission-mode bypassPermissions` in place of `acceptEdits`;
    `--setting-sources user`, Lamp's `--mcp-config` and the `--settings` hook
    stay.
  - Codex (writing chats run `codex app-server`): `thread/start` and
    `thread/resume` with `"sandbox": "danger-full-access"` and
    `"approvalPolicy": "never"`, on every open. A turn goes on only once the
    response states the thread holds what was asked (`sandbox.type`
    `dangerFullAccess` and `approvalPolicy` `never` with full access,
    `workspaceWrite` and `on-request` without); anything else ends the run
    before the turn, saying what Codex stated (`AgentCodexRun.refusal`). It
    reads `sandbox`, which the schema calls legacy, because
    `activePermissionProfile`, its successor, came back null from 0.170.
  - Antigravity: the session stays in `default` mode, and Lamp answers each
    `session/request_permission` with that request's `allow_once` option.
    Never `allow_always`, which writes a rule into the person's settings and
    then refuses every Antigravity reader chat (0039). Questions with set
    choices (`interaction_…`) are still turned down. The answer is decided
    under the writer's lock as it is written, as the card's are, so a request
    that loses the race with Turn Off and Stop is answered cancelled.

**Stop and Send, for every provider.** Each waiting message has one button
while a reply runs, **Stop and Send**: the message goes to the front of the
queue and the reply is stopped as Stop stops it; the queue, let go, sends it
first when the reply has ended, through a pane's own sending, with all its
preparation. Offered only where the pane could send the message (a reader
pane with no chapter can't, nor one still preparing another), and the new order is saved before the reply is
stopped: one that can't be saved leaves the reply running and the order as it
was, said, since a quit would otherwise bring back the old order. Nor does it
stop the reply for a message whose chat another Mac's copy has replaced on
disk, a legacy copy with no id included, or whose saved copy can't be read:
the message would be dropped once the reply ended, so the reply goes on and
the reason is said. **Not for OpenCode**: its Stop ends only `opencode run`, while
OpenCode's shared service can go on with the turn (see Rejected), so the next
message could reach a session still at work; its waiting messages wait for
the reply to end, as they always have, with no button. Not offered after Stop, at quit, with the AI
features off, under a Claude Terminal hold, for a message from another
conversation, or while another is being sent. Nothing is written into a
running turn, no user message is added inside one, and nothing is saved
mid-run.

**Unchanged:** reader chats, the AI-features switch, the API-key notice, the
usage-limit stop, the stall watchdog, redaction, Stop and its process-group
kill, and the collection of what a writing turn wrote.

## What follows

- Full access is the whole account: the agent can change the person's provider
  settings, Lamp's Application Support, the library and other writings, and
  reader chats and phone turns start from those settings. 0038's Antigravity
  edit guard no longer holds in such a chat. It can write the library directly,
  past the draft poll, pending writes and review marks.
- Stop reaches less: an unsandboxed command detaches more easily, and
  `AgentRunMembers` samples rather than traces.
- Codex's `never` refuses, rather than asks, for the person's other MCP
  servers' tools that change things.
- Under Claude's bypass mode, deny rules still block, and Claude's docs say a
  few actions still prompt; whether those reach Lamp's hook and card under
  `-p` has not been tried by hand.

### Recorded edge cases

- **The mark over-reports**: a turn stopped or failed before launch is still
  marked "Sent with full access on". It never leaves a turn that acted unasked
  unmarked.
- **A stopping reply keeps its access** for the stop's grace seconds, until the
  provider has exited; the strip says it is stopping.
- **Turning it on mid-reply** applies from the next message.
- **A phone's turn runs standard** while the strip on the Mac shows on.
- **Another Mac's New Chat landing mid-turn** loses the merge to the reply at
  the turn's end (the reply is newer), and the grant stands.
- **If the replacement wins instead**, the reply and its mark go with the old
  conversation, which the chat no longer holds: the mark is a reading aid on
  the conversation as kept, not a log of what ran with full access.
- **An undo from another Mac of a turn still running** removes it at its end,
  when the merge takes the undo in.
- **A Codex Terminal's `/clear` beside a Codex chat turn** loses to the reply
  at the turn's end, as it does today for every chat.
- **Turn Off before Send has no turn to stop**: a message still being prepared
  in the pane (`preparePrompt`) has not been sent, and is sent standard. Turn
  Off between the send and the launch (the run's probes, its instructions
  written) stops it before it starts.
- **Stop and Send with the last pane closed** sends the message when the chat
  is next opened: it waits at the front of the queue, kept on disk, and the
  pane that opens sends it first. Sending it without a pane skips preparation
  only a pane does — a reader chat's access policy, collecting the stopped
  writing turn, the AI-features switch, the conversation it belongs to — and
  Codex's second review of this release found five ways that went wrong.
- **A refused message's words are kept in one place**: in the queue when it
  can be saved; else in a pane still open, after any newer words in its
  draft; else on the chat, for the next pane to open, which takes them at
  once. They are never in two places, where one could be sent twice or
  deleted and brought back.
- **Stop and Send refused by an unreadable saved copy** leaves the reply
  running; the person can press Stop and send the message themselves.
- **Claude's protected paths are written unasked under full access.** Claude's
  documentation says `bypassPermissions` skips the prompt for writes to a
  folder's `.claude/` and `.git/`; the gate saw a write to the workspace's
  `.claude/` go through with no card. Both are inside the workspace, which a
  writing chat may edit.
- **The person's own Claude hooks run beside Lamp's.** `--setting-sources user`
  loads the person's user settings, so any `PermissionRequest` hook of theirs
  runs alongside the one Lamp passes with `--settings`, full access or not.
- **A critical-path removal still comes to Lamp's card** under
  `bypassPermissions`: Claude puts it to the `PermissionRequest` hook rather
  than running it (seen in the gate with `rmdir` of a folder above the
  workspace).
- **Codex's standard sandbox can write to temporary folders.** The
  `workspaceWrite` policy's defaults leave both `/tmp` and `$TMPDIR` writable
  (`excludeSlashTmp`, `excludeTmpdirEnvVar` false); the gate's resumed thread
  stated `excludeSlashTmp: true` and `excludeTmpdirEnvVar: false`, so
  `$TMPDIR` at least. That is the standard sandbox as it was before this
  record, not something full access changes.
- **Stop and Send with a usage-limit stop**: if the reply ends by Lamp's own
  stop (a usage limit) at the same moment, the queue is held and the message
  waits for the person's Send.

## Release gate

Passed, 2026-11-29, with codex-cli 0.170.0 and claude 2.1.332 (evidence:
`codex-log.jsonl`, `claude-stream.jsonl` and `hook.log`, kept with the
release-1 review).

- **Codex re-sandboxes a thread resumed standard.** Two real turns on one
  thread. The first, opened with `danger-full-access` and `never`, wrote a
  file outside the workspace unasked; its `thread/start` response stated
  `"sandbox": {"type": "dangerFullAccess"}` and `"approvalPolicy": "never"`.
  The second resumed the same thread with `workspace-write` and `on-request`;
  the response stated `"sandbox": {"type": "workspaceWrite", …}` and
  `"approvalPolicy": "on-request"`, and Codex asked approval for the same
  outside write, which was declined, and nothing was written. Lamp now refuses
  a turn whose thread states otherwise.
- **Claude under `bypassPermissions`** wrote inside the workspace's `.claude/`
  unasked, and put a critical-path `rmdir` to the `PermissionRequest` hook,
  so to Lamp's card, rather than running it.

## Rejected

- **Evidence-based marks** (writing the mark only when the provider confirmed
  the turn began with the access asked for — Codex's thread and `turn/started`,
  Claude's `system`/`init`, OpenCode's first work event, Antigravity's first
  allow): each provider's evidence was a different shape, two had to be read
  out of undocumented output, and three review rounds each found a launch that
  failed in between. The mark now says what Lamp asked, which Lamp knows.
- **A reply keeping access after Turn Off**, shown apart on the strip: it left
  a turn able to act unasked after the person had said no, and kept a second
  copy of the access that drifted from the first. Turn Off now stops it.
- **Native steering in release 1** (`turn/steer` into a running Codex turn): it
  needs a write into a running provider timed against the turn's end and
  Stop, a user message inside a turn (which paired devices read as a new turn),
  and a save mid-run (which can merge in synced turns and outdate the
  session). Release 2, with its own record and gate.
- **Kept across a quit, per writing, or for every chat**: a stored flag in the
  workspace could be granted by the agent to itself.
- **Full access for reader chats, or from the phone.**
- **Antigravity's `allow_always`**, another mode, or permission rules in
  `opencode.json`: each outlives the chat.
- **Stopping or holding a full-access turn when another conversation is
  written to its file.** Six review rounds (two on the first build, four on
  this release) each found another moment or writer it missed: a replacement
  between the send's reload and its save, one that looked older and won the
  merge, one written while the turn was prepared, one written mid-reply with
  no pane open, a legacy chat with no id, and one landing just before the
  turn's end. A hold or a stop changes only when `AgentChatTranscriptMerge`
  runs, not what it decides, and sync is not the only writer of a chat's file
  (a Terminal session's captured turns, `forgetSession`, a CLI's `/clear`).
  The grant now ends where Allow for This Chat's does, and the one check
  after the first save is all that stands between a lost question and a
  launch.
- **Giving a legacy chat a conversation id** when it is first sent to with
  full access: it changes how two Macs' copies of it merge, from a union to
  the newer copy winning, dropping the other Mac's turns.
- **Full access for OpenCode.** `opencode run` is a client of OpenCode 2's
  shared service, which Lamp leaves running by design (other sessions use
  it). Lamp stops a turn by signalling the client's process group, and the
  installed 2.0.32 client interrupts the session on the service only for
  SIGINT, not the SIGTERM Lamp sends, so an operation it had approved could
  go on after Turn Off and Stop cleared the warning, and Stop and Send could
  send before the old turn ended. OpenCode's default policy already allows
  most things, so little is lost. (`opencode run --auto` was the mechanism,
  passed only where `run --help` listed it.)
