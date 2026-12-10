#!/bin/bash
# Runs the Linux check on the host itself whenever core's or an app's main
# moves.
#
#   Scripts/linux/watch.sh             check the newest mains if not yet checked
#   Scripts/linux/watch.sh --install   install a systemd user timer that does
#                                      that every 15 minutes
#
# Meant for northtail, which is always on. It keeps clones of core and the two
# apps side by side in ~/lamp-linux-ci (or $LAMP_CI_DIR), fetched anonymously
# from GitHub, and runs `check.sh --host local` on core's main with the apps
# at theirs, from core's own copy of the script at that revision. The apps
# count because core's coverage checks read them, and a core commit pushed
# before its companion app commit is checked again once that lands.
#
# It checks the mains as they stand at each look, not every commit between
# two looks: a break pushed and fixed within 15 minutes can go unseen.
#
# Each result goes in results/<core>-<mac>-<ios>.txt, and the line
# "time<TAB>core<TAB>mac<TAB>ios<TAB>exit" in results/index.tsv, which
# `watch-notify.sh` on the Mac reads, says it is done: a run stopped before
# that line is run again. A check that could not start (a fetch, the host's
# tools, the image) leaves no result and is tried again at the next look; one
# that runs over 40 minutes is stopped and recorded as exit 124. It never
# records the ratchet.
#
# Not a gate on anything: a red result says a commit broke Linux, nothing
# more, until a non-Apple client ships.

main() {
  set -uo pipefail
  local base=${LAMP_CI_DIR:-$HOME/lamp-linux-ci}
  local repos="lamp-bible-core lamp-bible-macos lamp-bible-ios"

  if [ "${1:-}" = --install ]; then
    install_timer "$base"
    return
  fi

  mkdir -p "$base/results"
  # One watch at a time. The check itself takes the build host's own lock, so
  # it also waits for a check started from a Mac.
  exec 8>"$base/watch.lock"
  flock -n 8 || return 0

  local repo
  for repo in $repos; do
    if [ ! -d "$base/$repo/.git" ]; then
      git clone -q "https://github.com/mattsbennett/$repo.git" "$base/$repo" || return 1
    fi
    git -C "$base/$repo" fetch -q origin main || return 1
  done

  local core="$base/lamp-bible-core"
  local sha mac ios
  sha=$(git -C "$core" rev-parse origin/main) || return 1
  mac=$(git -C "$base/lamp-bible-macos" rev-parse origin/main) || return 1
  ios=$(git -C "$base/lamp-bible-ios" rev-parse origin/main) || return 1
  local key="$sha-${mac:0:12}-${ios:0:12}"
  grep -q "	$sha	$mac	$ios	" "$base/results/index.tsv" 2>/dev/null && return 0
  git -C "$core" checkout -q --detach "$sha" || return 1

  echo "checking core $sha, mac $mac, ios $ios"
  # The deadline is for the check, not for waiting on one started from a
  # Mac, so it starts once the build host's lock is free.
  mkdir -p "$HOME/lamp-linux-check"
  flock "$HOME/lamp-linux-check/lock" true
  local status
  LAMP_MAC_REV=$mac LAMP_IOS_REV=$ios timeout --kill-after=2m 40m \
    "$core/Scripts/linux/check.sh" --host local "$sha" > "$base/results/$key.part" 2>&1
  status=$?
  case $status in
    64|66|69|70)
      echo "core $sha: the check could not start (exit $status); trying again next time"
      tail -5 "$base/results/$key.part"
      rm -f "$base/results/$key.part"
      return 1
      ;;
  esac
  mv "$base/results/$key.part" "$base/results/$key.txt" || return 1
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$sha" "$mac" "$ios" "$status" \
    >> "$base/results/index.tsv" || return 1
  echo "core $sha: exit $status"

  find "$base/results" -name '*.txt' -mtime +90 -delete
  # The logs each check copies into the clone.
  find "$core/.build/linux-check" -mindepth 1 -maxdepth 1 -type d -name '[0-9a-f]*' -mtime +30 \
    -exec rm -rf {} + 2>/dev/null
  return 0
}

# The timer runs the copy of this script in the core clone, which each run
# moves to core's main: the newest version, from the second run on.
install_timer() {
  local base
  base=$(mkdir -p "$1" && cd "$1" && pwd) || return 1
  local units="$HOME/.config/systemd/user"
  mkdir -p "$units" || return 1
  # An ssh session that isn't a login has no runtime directory, without which
  # systemctl can't reach the user's manager.
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  if [ ! -d "$base/lamp-bible-core/.git" ]; then
    git clone -q https://github.com/mattsbennett/lamp-bible-core.git "$base/lamp-bible-core" || return 1
  fi
  cat > "$units/lamp-linux-ci.service" <<EOF || return 1
[Unit]
Description=Lamp: the Linux check on the newest mains

[Service]
Type=oneshot
Environment="LAMP_CI_DIR=$base"
ExecStart=/bin/bash "$base/lamp-bible-core/Scripts/linux/watch.sh"
TimeoutStartSec=50min
EOF
  cat > "$units/lamp-linux-ci.timer" <<'EOF' || return 1
[Unit]
Description=Lamp: look for new mains every 15 minutes

[Timer]
OnBootSec=5min
OnUnitActiveSec=15min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload || return 1
  systemctl --user enable --now lamp-linux-ci.timer || return 1
  systemctl --user list-timers lamp-linux-ci.timer --no-pager
  # Without lingering, a user's timers stop at logout and don't start at boot.
  if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" != yes ]; then
    echo "watch.sh: lingering is off for $USER, so the timer runs only while you're logged in;"
    echo "  turn it on with: sudo loginctl enable-linger $USER"
  fi
}

# Read whole before running, since a run checks out a new copy of this file.
main "$@"
exit
