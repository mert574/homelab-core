#!/usr/bin/env bash
# hub-status-fetch copies the session counts of the hub to
# ~/.local/state/hub-status for greeting.sh. On a failure it keeps the old file,
# and the epoch in it makes the greeting say the hub is offline after a while.

out=$HOME/.local/state/hub-status
line=$(ssh -o BatchMode=yes -o ConnectTimeout=5 \
  -o ServerAliveInterval=5 -o ServerAliveCountMax=2 hub cat /run/hub-status/status) || exit 1
[[ $line =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || exit 1
mkdir -p "${out%/*}"
printf '%s\n' "$line" >"$out.tmp" && mv "$out.tmp" "$out"
