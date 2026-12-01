# 0116. A run's group is killed until no one is left in it

Status: Accepted, 2026-12-01. Mac 251e711a (the kill until empty), 9d5b2885
(two misses, one limit for all groups; Codex round 1) and 817c5803 (what
left the group is ended after the first kill; Codex round 2) on main. Held
by `AgentSpawnedProcessTests`: `aGroupKillReachesAMemberTheFirstKillMissed`,
`aGroupIsEmptyOnlyAfterTwoMisses` and `groupsAreKilledTogether`.
Follows 0083 (a Stop asks, then kills the group 5 s later).

## Context

A writing's or reader's chat runs its agent CLI in a process group of its
own (`AgentSpawnedProcess`), and Lamp ends what a run started by killing
that group: after a Stop's grace (`stopGraceSeconds`), when a run ends
(`endWhatTheRunLeft`), and for helpers (`AgentHelperProcesses.end`). Each
sent one `killpg(group, SIGKILL)`.

On macOS one group kill is not enough. A process being forked as its group
is signalled can miss the signal. Measured on the owner's Mac on
2026-12-01: `(trap "" TERM; echo ready; sleep 600) & exit 0`, killed the
moment "ready" was read, left the sleep alive in 22 of 300 runs; with the
child exec'd into its last process before "ready", 0 of 300. The escaped
process keeps the run's output open, so the run never ends and its chat
stays busy. It was found as a test that "failed a 5 s wait under load"
(`aChildThatIgnoresStopIsStillKilledAfterItsParentHasGone`, Mac eab20daf).

## Decision

`AgentSpawnedProcess.killGroups(_:)` (and `killGroup()` for one) kills each
group again until `killpg` reaches no one, and every place that killed a
run's group calls it.

- A killed process leaves its group as it exits, so a group is empty once
  `killpg` fails: with EPERM while the unreaped process still holds the
  group's number, and with ESRCH after.
- One miss is not proof. Darwin lists a group's members before it signals
  them, so a member forking and exiting during the list can leave a child
  the list missed. A group counts as empty after two misses in a row.
- Every group is killed on each pass, 5 ms apart, under one limit shared by
  all: at most 200 passes, about a second. Quit ending several helpers
  waits about a second in all, not a second each, and a process that can't
  die (stuck in the kernel) is not waited out for ever.
- The Stop's kill after its grace and the end of a run send one group kill
  first, then end the members that left the group (`AgentRunMembers`),
  then kill the group again until it is empty, so a tool in a group of its
  own isn't left writing the draft while the retries run.
- As with `signalGroup`, nothing is sent once the process is released and
  its number may be another's; the lock is held only for each kill, so
  `isRunning` and the rest aren't held up.

`AgentRunMembers.endAll`, for members that left the group, still kills
each once. Their groups' leaders are not Lamp's to hold, so a repeated kill
there could reach a number given to someone else.

## Test

A member joins the run's group through a test-only hook
(`AgentSpawnedProcess.afterAGroupKill`, run after each pass):

- **After the first kill.** A process forked as the first kill landed is
  in the same position. The member is gone, and the group reaches no one,
  once `killGroup` returns. With a single kill (`limit: 1`) the member
  survives, every run.
- **After the first miss.** Taking one miss for an empty group leaves the
  member alive.

A third test checks that two groups have both been killed after the first
pass; killing them one after another fails it. None depends on a clock.

## Wrong first

- **One failed `killpg` was taken for an empty group** (Codex round 1).
  The kernel's snapshot of the group's members can miss a child forked
  during it.
- **Each group got its own retry window, in turn** (Codex round 1). Quit,
  on the main thread, waited about a second per group before the next
  group got even its first kill.
- **The retries came before `endAll`** (Codex round 2), so a tool that left
  the group could go on editing for up to another second.

## Rejected

- **Killing once and hoping.** That was the old behaviour.
- **Sending SIGSTOP to the group first, then SIGKILL**, to freeze forks.
  The stop can miss a forking process just as the kill can.
- **Waiting for the run's output to end**, then killing again. That ties
  the kill to the reading, and gives no bound when a member is stuck.
