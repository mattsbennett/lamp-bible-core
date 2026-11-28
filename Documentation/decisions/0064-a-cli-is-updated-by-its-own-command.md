# 0064. A CLI is updated by its own command

Status: Accepted, 2026-11-28. Mac `AgentCLIUpdateSupport` (pure) and
`AgentCLIUpdateService`, in the AI Provider Accounts rows of Settings. Held
by `AgentCLIUpdateSupportTests` and `AgentCLIUpdateServiceTests`. Planned by
Fable.

## Context

The owner asked to see when the agent CLIs have updates, and to start
them, within each provider's terms. Offered the choice, the owner wanted
both an Update button and an "available" line where one can be shown.

No CLI documents a check-only command. `claude update`, `codex update`,
`opencode upgrade` and `agy update` each check and install in one step.

On the owner's Mac, three of the four were behind: Codex at 0.170.0
(newest 0.172.0), OpenCode at 2.0.32 (newest 2.4.2), and Antigravity at
1.5.14 (newest 1.5.19).

## Decision

- **The update is the CLI's own documented command,** run in the existing
  terminal sheet on the executable Lamp launches. Lamp installs nothing.
- **"Available" is shown only from a public source the CLI itself reads,**
  chosen by how it was installed. The install method is read from the
  executable's real path.

  | CLI | Install | Source |
  |---|---|---|
  | Claude Code | native or npm | npm `@anthropic-ai/claude-code` dist-tags, by `autoUpdatesChannel` |
  | Claude Code | Homebrew cask | the cask's `version` |
  | Codex | standalone | GitHub `openai/codex` latest release, never a prerelease |
  | Codex | npm or cask | npm `@openai/codex`, or the cask |
  | OpenCode 2 | curl or npm | npm `@opencode/cli` |
  | OpenCode 2 | Homebrew formula | the formula's stable version |

- **When it asks.** Only when the provider rows appear or Refresh is
  pressed. An answer is kept for six hours, and a failure waits 15 minutes.
  The request sends no cookies or credentials, and its User-Agent names only
  the app. After an update, the version is read again with no request.
- **Only newer is "available".** A stable channel is never offered a
  downgrade, and a prerelease is never offered.
- **What the row says.** "Version 0.170.0 · 0.172.0 available" with an
  "Update…" button. "Version 2.1.332 · up to date" with no button. Where Lamp
  can't tell, the version with "Check for Update…". The Settings footer says
  what is looked up, and where.

## Rejected

- **Claude's own `downloads.claude.ai/…/latest`.** Only its bucket is
  documented, not those names. npm's terms plainly allow reading the
  registry, and it serves the same tags.
- **releases.openai.com for Codex.** OpenAI's terms forbid programmatic
  extraction from its services. GitHub and Homebrew are what Codex itself
  checks.
- **Any check for Antigravity.** Its only source is an undocumented updater
  endpoint, and its terms bar third-party tools from the service. It updates
  itself, and Lamp shows its version and offers `agy update`.
- **Reading a CLI's private cache,** such as `~/.codex/version.json`. Lamp
  uses documented interfaces only.
- **Checking at launch, on a timer, or anywhere outside Settings.** No
  request is made that the reader didn't occasion.

## Review

Codex reviewed this in three rounds.

- **Round one: six P2s.** They were Homebrew updates, a stable Claude's
  downgrade, overlapping checks, a failure turned back into "up to date",
  the executable run, and OpenCode's tap. All were fixed.
- **Round two.** Every fault it found was in those fixes, so by 0022's rule
  they were cut rather than patched:
  - checks for a provider run one after another;
  - a native Claude on its stable channel is offered no update at all;
  - the menu's Check for Update… is gone.
- **Round three** found faults only in round two's fixes, which stops the
  loop. Its cheap findings were fixed: a stable Claude's guard is decided
  before its version is read, and `brew` comes from the CLI's prefix, under
  Rosetta for an Intel Homebrew. Left, as rare and costing at most one wrong
  button for a moment:
  - **A channel changed in Claude's settings while a check's request is
    out.** The check finishing on the old channel can publish Update… until
    the next check reads the new one.
  - **The clock set back behind a held answer.** A failed forced check can
    show the older "up to date" until the next check.
