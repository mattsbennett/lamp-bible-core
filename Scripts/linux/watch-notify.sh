#!/bin/bash
# Tells this Mac what northtail's Linux checks found since it last looked.
#
#   Scripts/linux/watch-notify.sh             post what is new (notifications)
#   Scripts/linux/watch-notify.sh --print     print it instead, changing nothing
#   Scripts/linux/watch-notify.sh --install   run it from a launchd agent every
#                                             15 minutes and at login
#
# Reads results/index.tsv, which `watch.sh` adds a line to for each check, and
# posts a notification for each failed check, and one when a check passes
# again after a failure. It remembers how many lines it has handled, so a Mac
# that slept through a failure is told when it wakes. When the host can't be
# reached, or a notification can't be posted, it stops there and starts from
# that line next time.
#
# --install copies this script to ~/Library/Application Support/lamp-linux-ci
# and runs that copy, since a launchd agent may not read ~/Documents, where
# the checkout is; install again after changing it. LAMP_CI_HOST and
# LAMP_CI_RESULTS, set when installing, go into the agent.

# The host, the results folder there (from its home directory) and this
# Mac's memory of what it read; a test points them elsewhere.
host=${LAMP_CI_HOST:-northtail}
results=${LAMP_CI_RESULTS:-lamp-linux-ci/results}
state=${LAMP_CI_STATE:-"$HOME/Library/Application Support/lamp-linux-ci"}
label=com.lampbible.linux-check-notify

if [ "${1:-}" = --install ]; then
  agent="$HOME/Library/LaunchAgents/$label.plist"
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" "$state"
  cp "$0" "$state/watch-notify.sh"
  cat > "$agent" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$state/watch-notify.sh</string></array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>LAMP_CI_HOST</key><string>$host</string>
    <key>LAMP_CI_RESULTS</key><string>$results</string>
  </dict>
  <key>StartInterval</key><integer>900</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/lamp-linux-check-notify.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/lamp-linux-check-notify.log</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$agent" && echo "installed $agent"
  exit
fi

mode=${1:-notify}

# The text goes to a fixed script as its arguments, never into its source:
# it comes from another machine.
say() {
  if [ "$mode" = --print ]; then
    echo "$1: $2"
  else
    osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
      -e 'end run' "$1" "$2" > /dev/null
  fi
}

mkdir -p "$state"
# What was handled, and the last result among it, kept as one line replaced
# whole, so the two never describe different rows.
{ read -r seen last < "$state/checkpoint"; } 2>/dev/null
case "$seen$last" in *[!0-9]*|"") seen=0 last=0 ;; esac

# The line count, where the reading starts (from the top if the index is
# shorter than what was read: it was started again), and at most 200 lines
# from there. The rest come at the next look.
index=$(ssh -o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 \
  "$host" "f=$(printf %q "$results")/index.tsv; [ -f \"\$f\" ] || exit 1
    n=\$(wc -l < \"\$f\"); s=$seen; [ \"\$s\" -le \"\$n\" ] || s=0
    echo \"\$n \$s\"; tail -n +\$((s + 1)) \"\$f\" | head -n 200") || exit 0
read -r total from <<< "$(printf '%s\n' "$index" | head -n 1)"
case "$total$from" in *[!0-9]*|"") exit 0 ;; esac
[ "$from" = "$seen" ] || last=0

handled=$from
while IFS=$'\t' read -r when core mac ios status; do
  # A line that isn't three revisions and an exit is skipped, not shown.
  if ! [[ $core =~ ^[0-9a-f]{40}$ && $mac =~ ^[0-9a-f]{40}$ && $ios =~ ^[0-9a-f]{40}$ && $status =~ ^[0-9]{1,3}$ ]]; then
    handled=$((handled + 1))
    continue
  fi
  if [ "$status" != 0 ]; then
    say "Lamp: Linux check failed" \
      "core ${core:0:8} (mac ${mac:0:8}, ios ${ios:0:8}), exit $status. Log: $host ~/$results" || break
  elif [ "$last" != 0 ]; then
    say "Lamp: Linux check passes again" "core ${core:0:8}" || break
  fi
  last=$status
  handled=$((handled + 1))
done < <(printf '%s\n' "$index" | tail -n +2 | grep .)

# A look with --print changes nothing, so it can be tried.
[ "$mode" = --print ] && exit 0
echo "$handled $last" > "$state/checkpoint.part" && mv "$state/checkpoint.part" "$state/checkpoint"
