# Sharing the long test runs

Several sessions work on Lamp at once, and the full suites are what they wait
for longest. So finished changes share one full run, and are pushed together.

## What each change still runs by itself

- Its focused tests each round (`Scripts/lampcheck`), and core's record and
  rule checks.
- Where it changes a screen, that screen's own UI tests, before it is pushed.
- Where it changes what the phone calls in core, the phone's unit tests,
  before core is pushed.

## The queue and its keeper

One session at a time keeps the queue, and answers for it. The keeper gives out
turns, both to shared runs and to changes that run by themselves, so two
sessions never hold the same repos: whoever starts first finishes. A turn names
its repos, its commits and when it began, and nobody else pushes to those repos
until it ends. A turn ends with its push, or as soon as its run fails, so
finding a failure never holds main: what passes later takes a new turn. If its
session goes quiet, the keeper checks with it and ends the turn.

"The full gate" below is the list in the `lamp-change-workflow` skill, whole:
the suites of core, the Mac and, where it or core changed, the phone, the Xcode
builds of both apps, and core's Linux check.

## Changes that never share a run

A change that could lose, overwrite, delete or expose someone's data runs the
full gate by itself, on the commits that are pushed: sync records, migrations,
deletion, the overwriting or deletion of writings and their files, the move of
someone's data into the library, and wiping or changing a server. It takes a
turn from the start of that run to its push. For these a test's pass on a rerun
isn't enough: say what caused the first failure, or run its whole suite again.

## A shared run

1. **Join.** A reviewed change joins the queue with its session, repos, exact
   commits, what it touches, and its session's word that it is ready to push.
2. **Start.** The keeper starts a run at three or four changes, or when one
   has waited an hour, alone if need be, and tells every session what is in it.
3. **Rebase.** The keeper rebases the changes onto `origin/main`. A conflict
   goes back to the later change's session, which settles it before the run.
   A clean rebase can still fail to build, so the builds and the focused tests
   of each change come first.
4. **Run.** The full gate runs once, on the exact commits to be pushed, core
   with the apps built against it. If main moves all the same, the run is
   repeated on the new commits.
5. **A failure.** The failing tests run alone first, and are checked against
   [KnownFlakes.md](KnownFlakes.md). One shard may be rerun by itself on the
   same commits, and its pass counts if the cause of the failure is known.
   Otherwise the changes are parted to find the one that fails, which goes back
   to its own session with the log's path. The rest take a new turn, rebased
   without it, and the full suite of each repo it touched runs again on those
   new commits.
   Nobody mends another session's change to get a run through.
6. **Push.** The keeper pushes the commits that passed, and names each change's
   session and commit.
7. **Clean up.** Each session then removes its change's worktree set
   (`git worktree remove`), and minitail drops its copy at the next run from
   anywhere. This ends every turn, a change that ran by itself included. Keep
   derived data inside the set, since nothing clears it elsewhere.

## The phone's UI suite

A UI test is failed by any crash of an app called Lamp Bible on the same Mac,
another simulator's included ("Critical process Lamp Bible crashed in
(null)"). So nobody runs a mutant that crashes the app beside it, and such a
failure is checked against the simulator's own log before it is believed.

All of it runs before every push that touches the phone, as part of the
phone's `Scripts/phonesuite`, and before any install on a device or any
release. There is no nightly run. Whoever started a run reads its result, and
sends a failure that isn't theirs to the session whose change it is.
