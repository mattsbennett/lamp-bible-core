# 0096. Stop interrupts an OpenCode turn, which runs on the shared service

Status: Accepted, 2026-11-30, after the owner's real-turn gate (below). Mac
branch `opencode-standalone`, rebased on origin/main 61d227f6:

- 406523f0 (with its `--standalone`, which 3d844961 takes out again): flags a
  help lists, matched by line (`AgentChatCLIHelp.lists`).
- 125d9e0f, c4cef598, c7cf6eaf: the interrupt before the stop
  (`AgentCLIStopOrder`, `AgentCLIProcessRunner.stop`), its policy set before
  launch (`adopt`), and nothing sent before the start.
- 50735cee: the prompt on standard input
  (`AgentChatLaunchArguments.standardInput`).
- 3d844961, 38b5aeea, a276336b: every turn on the shared service; after any
  stop of a started OpenCode turn, the warning and a hold kept across a quit
  (`openCodeStopMayLeaveWorkRunning`, `AgentChatStopNotice`, `settleStop`).
- 60b5f9ba, f156f516, f5814eab, e943dc99, 297f852d: reader settings in V2's
  shape for a version read as 2 or later, held to the program that gave it
  (`readOnlyOpenCodeJSON`, `openCodeReaderSettingsMajor`,
  `AgentCLIProcessRunner.versionReading` and `identity`).

Held by:

- `ReaderChatSupportTests`: `noOpenCodeTurnRunsOnAPrivateServer`,
  `onlyAListedFlagCountsAsTaken`,
  `aStoppedOpenCodeTurnMayStillBeWorkingAndHoldsWhatWaits`,
  `openCodesPromptGoesOnItsInputAsWritten`,
  `aReaderChatsOpenCodeSettingsAreVersionTwosShape`,
  `versionOneKeepsItsOwnShapeAndATurnWritesTheOneItFinds` and
  `aReaderTurnWritesForTheVersionLastReadWhenItCantReadOne`.
- `AgentRunnerStopsOnceTests`: `onlyAnOpenCodeRunIsInterruptedBeforeItIsStopped`,
  `aRunThatEndsOnItsInterruptIsNotStopped`, `anOpenCodeRunIsInterruptedFromItsStart`,
  `theInterruptIsOpenCodesRunAlone`, `aRunReadsItsInputWhole`,
  `aVersionIsKeptForTheProgramItWasReadFrom`,
  `aVersionHoldsOnlyForTheProgramThatGaveIt` and
  `aRunThatCouldNotStartIsNotStarted`.
- `AgentChatModelTests.aStoppedOpenCodeTurnThatMayGoOnHoldsWhatWaitsAcrossAQuit`.
- `AgentRunMembersTests.aPrivateOpenCodeServerIsTheRunsWork`.

## Context

Lamp runs an OpenCode turn as `opencode run --format json …` and stopped it by
signalling the run's process group: SIGTERM, then SIGKILL after 5 s. In
OpenCode 2, `run` is only a client. It starts or reuses one background service
for the whole account, `opencode serve --service`, and that service runs the
session. Lamp spares the service (`AgentRunMembers`), because it serves every
OpenCode session, not just this run.

SIGTERM just ends the client. So after Stop the service went on with the
turn's current step and its tools, in every OpenCode chat, writing and reader,
and a following message could reach the same session in the middle of that
step.

Everything here was tried on 2026-11-29 with OpenCode 2.0.32, in a scratch
HOME, against a fake model on localhost. No real model was called. The fake
answers with one shell call (`sleep 300`), with Lamp's tool, or with a Code
Mode `execute`.

- **SIGTERM on the shared service.** It ended the client in 0.15 s. The
  service, and the tool's `zsh` and `sleep` below it, kept running.
- **SIGINT on the shared service,** as Ctrl-C would send. It ended the
  client and the tool, and marked the session "interrupted".
- **A session ended by SIGTERM stays marked as running** (`time_suspended`).
  The next time the shared service starts, it takes the session up again
  unasked, with "The server restarted while you were working. Continue from
  where you left off without repeating completed work.", up to 10 times. An
  interrupted session isn't marked. At the service's next start, the
  SIGTERM-stopped session was resumed (messages 2 → 5) and the interrupted
  one wasn't (3 → 3).
- **`--standalone` gives a run a private server**, `opencode serve --stdio
  --port 0`, which ends with the run. But a fresh server sends its first
  model request before its MCP servers connect. The request went out at
  about +0.35 s and `lamp` connected at about +0.37 s, three times out of
  three. On a private server an `execute` sent at once found "Unknown tool
  'lamp.ping'", where a warm service found the tool. OpenCode documents no
  wait for MCP readiness.

## Decision

- **Every OpenCode turn runs on the shared service.** Lamp passes no
  `--standalone`, for writing or reader.
- **Every OpenCode run is interrupted before it is stopped.** Stopping an
  `opencode run` sends its group SIGINT. The group holds only the `run`
  client, so that reaches exactly what Ctrl-C in a terminal would. The
  client interrupts the session on the service. If the run is still going
  `acpCancelGraceSeconds` (2 s) later, the usual SIGTERM and SIGKILL follow.
  The worst case stays inside what quitting, and 0083's launch, wait for. A
  Stop pressed again during those 2 s does nothing more.
  - The policy is set as the process is made the running one, under the same
    lock, before it starts. A Stop in that window sends nothing, not even the
    group stop's later SIGKILL, and the run's own check after its start sends
    the interrupt.
  - Other CLIs aren't sent SIGINT.
- **The stop relies on the client's SIGINT handler, and can't be confirmed.**
  Ctrl-C is how a CLI is interrupted, but OpenCode doesn't document what its
  handler does. The client's exit proves nothing: 2.0.32 ignores its
  interrupt request's errors and exits 130 either way. So after any stop of
  a started OpenCode turn, on version 2 or later or an unknown version, the
  notice adds "OpenCode may still be finishing the step it was on." The
  messages waiting are held for the person's Send, so the next one can't
  resume a session still at work, and the words stay up. The hold is the
  one kept across a quit (`holdQueue`, as 0083's Terminal hold is), for the
  person's Stop and the watchdog's alike. A stop by Lamp says its reason
  once, with the same line, in the pane and in the notification. Not for a
  turn that never started: stopped before its launch, or whose setup or
  spawn failed. If a
  release drops the handler, a stopped turn keeps running on the service, as
  before this record, and the notice says it may. This matters in reader
  chats too, whose Lamp tools can, with the setting on, start a writing.
  - OpenCode's server API, marked experimental on its docs page, can say
    whether a session is still running (`GET /api/session/active`, "Sessions
    missing from the result are idle"), and can interrupt one with an answer
    (`POST /api/session/{id}/interrupt` → `{"interrupted": bool}`). Lamp can
    reach both through the CLI's documented `opencode api`. In the scratch
    HOME, mid-`sleep`, the session was listed as running, and after the
    SIGINT the list was empty and the interrupt answered `false`. Lamp
    doesn't use the API yet. It is experimental, it would cost a process per
    Stop, and it needs the turn's session ID in the stop path. It is the way
    to confirm a stop, if the owner wants one.
- **Flag probes match a help line, not the text.** A flag counts as listed
  only when a help line starts with it among that line's option names. This
  covers Claude Code's `--system-prompt-snapshot` and Codex's
  `--ignore-rules`. Substring matching gives false positives, such as
  OpenCode 2.0.32 naming `--standalone` inside `--print-logs`' description.
- **The prompt goes on standard input.** On the command line, 2.0.32 does
  three things to it. It sends what follows `--` twice. It wraps any argument
  that holds a space in quotes, escaping the quotes inside. And a message
  starting with `-` is read as a flag, so it prints its usage and exits 0.
  Given on a standard input that isn't a terminal, the message reached the
  model once and exactly as written: a leading `-`, quotes and new lines all
  kept, on a new session and a resumed one.
- **Reader chats' settings use V2's shape for a version read as 2 or later.**
  The reader's `opencode.json` then puts Lamp's server under `mcp.servers.lamp`
  with `"codemode": false`, and the agent under `agents."lamp-reader"` with
  `system` and `permissions: [* deny, lamp_* allow]`, where the last
  matching rule wins.
  - With a version read as 1, or none read yet, it keeps V1's file. A turn
    whose version probe fails uses the last version read from that program,
    else 1. The program is known by its identity, meaning its resolved path,
    inode, change time and size, as the version cache knows it. Another
    installation, or the same one updated, isn't taken for the one read. The
    probe returns the identity of the program it read, and the turn checks
    it again just before launching; if the program was replaced in between,
    the turn uses no version read (V1's settings unless the new program's
    version was read before), and no `--pure`. V1's file on OpenCode 2 runs with no Lamp tools, as
    before; V2's on OpenCode 1 fails its validation and the chat with it.
    Treating unknown as current is right only for flags that degrade safely.
  - The workspace is prepared before a turn knows the version, using the
    last version read. The turn writes the file again for the version it
    settles on, only where it differs, before starting OpenCode. A write that
    fails stops the turn and says why.
  - In V1's shape, OpenCode 2 started Lamp's server in Code Mode. Code Mode
    tools are reached only through `execute`, which `"*": "deny"` denied, so
    the reader had no Lamp tools. Denying `execute` didn't list them
    directly, and `codemode` under V1's shape is ignored. Allowing `execute`
    is out, because its code may `fetch`.
  - With V2's file, a warm service offered the reader exactly `lamp_ping`:
    no `execute`, shell, edit or web tools. The fake model called it and got
    its answer. That held when the person's own settings allowed everything
    (V1 and V2 forms), and when the person had a global `lamp-reader` agent
    of their own that allowed everything.

## What follows

- **Sessions live in storage.** OpenCode keeps them in SQLite at its data
  path, `~/.local/share/opencode/opencode.db`. A run with `--session <id>`
  carried on the conversation. A session stopped mid-tool resumed with that
  tool recorded as interrupted.
- **Configuration and checks are unaffected.** The service reads the run's
  folder, since Lamp sets the working directory and `PWD`. 0043 vouches by
  bytes for the writing's file (`openCodeJSON`), which hasn't changed; the V2
  shape is the reader's file alone, which 0043 doesn't check. Lamp's
  reader-chat refusal rule (`AgentACPRun.readerRefusal`) reads Antigravity's
  settings only. OpenCode's reader agent rules come after the person's own
  and the last match wins, so the person's allows can't widen them, as
  tried above.
- **Edge case: a stop that did end the work still warns and holds.** Lamp
  can't tell, so every stop of a started OpenCode turn says the step may
  still be finishing and waits for the person's Send. The cost is one
  click; a confirmation through the experimental API above would remove it.
- **Edge case: a program replaced between the version check and the
  launch.** The check is repeated just before launch, so the window is the
  launch itself.
- **Edge case: the first turn in each new chat folder, and after any
  service start.** OpenCode starts a folder's MCP servers only when that
  folder's first turn arrives, and sends the turn without waiting for them,
  on the shared service as on a private one. Seen at the owner's gate: a new
  chat's first turn went to the model without Lamp's tools, and later turns
  had them (the reader was offered exactly 34 `lamp_*` tools and called
  two). So the first turn of every new reader chat, and the first writing
  turn after a service start or restart, has no Lamp tools. This is
  OpenCode's behaviour and came before this record: before it, reader chats
  had no Lamp tools on any turn (V1's settings), and now they lack them only
  on a new chat's first turn.
- **Follow-up: warm a new chat folder's MCP before its first turn.** `opencode
  mcp list` doesn't see a folder's settings ("No MCP servers configured").
  The server API's `GET /api/mcp` ("Retrieve configured MCP servers and their
  connection status"), sent through the CLI's documented `opencode api` with
  the documented `location[directory]` query parameter
  (`/api/mcp?location%5Bdirectory%5D=<folder>`), boots that folder on the
  shared service and starts its servers. In the scratch HOME the first call
  answered `[]`, a second a second later `[{"name":"lamp","status":
  {"status":"connected"}}]`, and the folder's first turn was then offered
  `lamp_ping`, where an unwarmed folder's was offered nothing. A turn could
  ask that until `lamp` is connected, with a short limit, before it starts.
  The API is marked experimental on its docs page.
- **Edge case: the prompt on standard input.** This rests on what the 2.0.32
  binary does (`run` appends a standard input that isn't a terminal to its
  message) and on `run --help` calling the message optional. It isn't a
  documented promise; the CLI page shows only `opencode run "<message>"`. A
  release that stopped reading standard input would get an empty message and
  refuse it ("You must provide a message"), a visible failure rather than a
  wrong answer.
- Not changed: OpenCode's Terminal session, which runs the person's own
  `opencode` on the shared service.

## Rejected

- **`--standalone`, a private server per turn.** It ends the work with the
  run whatever the interrupt does, but it makes every turn a first turn, and
  a fresh server's first model request doesn't wait for MCP. A writing
  turn's first lookup found "Unknown tool"; a reader's request listed no
  Lamp tools. OpenCode documents no readiness check to wait on. The gate
  showed the shared service has the same first-turn gap for each new folder,
  so this argument is weaker than it first looked: the difference is every
  turn against a new folder's first. Standalone stays out for that, for a
  server start per turn, and because the interrupt it was to make
  unnecessary is what the gate showed works.
- **A server Lamp runs itself** (`opencode serve` per chat, with `run
  --server <url>`). Its MCP servers would be warm, but Lamp would manage a
  port, a password and a server's lifetime, and it would still need the
  interrupt to stop a turn.
- **Allowing `execute` to a reader,** because its code may `fetch`.
- **The prompt as one argument with no `--`.** It is documented, but the
  model gets it in quotes, and a prompt starting with `-` prints the usage.
- **Unknown version read as current for the reader's settings.** V2's file
  on OpenCode 1 fails outright.

## The owner's real-turn gate

Run 2026-11-30 on d64e4ddd (the same code as 297f852d before its rebase), on
the installed OpenCode 2.0.32 with a real model, in 6 turns (logs in
`scratchpad/ocgate-tools/t1.log`–`t6.log`):

1. **Resume**, writing and reader: passed.
2. **Stop ends a running tool:** passed. One SIGINT; the client exited 130 in
   5 ms, the tool was aborted, there was no `stopped.txt` and no `sleep`
   left.
3. **The next message carries on:** passed.
4. **No unasked resumption** after `opencode service restart`: passed.
5. **Lamp's tools:** passed where Lamp's server was already running: the
   reader was offered exactly 34 `lamp_*` tools and called two. A new chat's
   first turn had none (the edge case above).
6. **The prompt arrives once and unquoted** on standard input: passed.
7. **Startup cost:** not measured cleanly; the machine was under load 3–10.
