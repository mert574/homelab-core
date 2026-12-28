#!/usr/bin/env bash
# greeting prints one status line for a new terminal, for example
#
#   laptop · Mon 28 Dec 12:45 · hub: 3 running, 1 needs you
#
# The line has the short host name, the time and the regent sessions on the
# hub. It adds a warning when a Mac runs on a battery at 20% or less, and when
# the notes clone has not synced for over an hour. It prints nothing when
# stdout is not a terminal.
#
# Usage: greeting
#
# Environment:
#   HUB_STATUS      File with one line "<epoch> <running> <needs>", written by
#                   hub-status. Default: ~/.local/state/hub-status. The hub
#                   counts as offline when the file is missing or broken, or
#                   when its epoch is more than 5 minutes old.
#   XDG_STATE_HOME  Where notes-sync keeps its state. Default: ~/.local/state.
#
# It starts no network call and few processes, so the shell opens fast. It
# runs on the bash 3.2 of macOS too.

[ -t 1 ] || exit 0

read -r now when <<EOF
$(date '+%s %a %-d %b %H:%M')
EOF
host=${HOSTNAME%%.*}
line="$host · $when"

status_file=${HUB_STATUS:-$HOME/.local/state/hub-status}
hub="hub: offline"
if read -r epoch running needs 2>/dev/null <"$status_file" &&
  [[ "$epoch $running $needs" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] &&
  ((now - epoch <= 300)); then
  hub=""
  ((running > 0)) && hub="$running running"
  ((needs > 0)) && hub="${hub:+$hub, }$needs needs you"
  [ -n "$hub" ] && hub="hub: $hub"
fi
[ -n "$hub" ] && line+=" · $hub"

if [[ $OSTYPE == darwin* ]]; then
  [[ $(pmset -g batt) =~ ([0-9]+)%\;\ discharging ]] &&
    ((BASH_REMATCH[1] <= 20)) && line+=" · battery ${BASH_REMATCH[1]}%"
  stat_mtime=(stat -f %m)
else
  stat_mtime=(stat -c %Y)
fi

# notes-sync writes "ok" to its status file after a full sync. After a failed
# sync the last good fetch is the best guess.
sync_status=${XDG_STATE_HOME:-$HOME/.local/state}/notes-sync/status
synced_file=$HOME/.claude/knowledge/.git/FETCH_HEAD
if read -r result 2>/dev/null <"$sync_status"; then
  [ "$result" = ok ] && synced_file=$sync_status
  if synced=$("${stat_mtime[@]}" "$synced_file" 2>/dev/null) && ((now - synced > 3600)); then
    line+=" · notes: not synced for $(((now - synced) / 3600))h"
  fi
fi

printf '%s\n' "$line"
