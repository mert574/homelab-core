#!/usr/bin/env bash
# greeting prints one line for a new terminal: the host, the time, the sessions
# on the hub and a warning when the battery is low or the notes are not synced.
#
# It makes no network call. The hub part comes from HUB_STATUS (default
# ~/.local/state/hub-status), a file with one line "<epoch> <running> <needs>".
# It runs on the bash 3.2 of macOS too, so no newer bash features.

[ -t 1 ] || exit 0

read -r now when <<EOF
$(date '+%s %a %-d %b %H:%M')
EOF
host=${HOSTNAME%%.*}
line="$host · $when"

status_file=${HUB_STATUS:-$HOME/.local/state/hub-status}
hub="hub: offline"
if read -r epoch running needs extra 2>/dev/null <"$status_file" &&
  [[ "$epoch $running $needs" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] && [ -z "$extra" ] &&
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

fetch_head=$HOME/.claude/knowledge/.git/FETCH_HEAD
if [ -e "$fetch_head" ] && synced=$("${stat_mtime[@]}" "$fetch_head" 2>/dev/null) &&
  ((now - synced > 3600)); then
  hours=$(((now - synced) / 3600))
  line+=" · notes: not synced for ${hours}h"
fi

printf '%s\n' "$line"
