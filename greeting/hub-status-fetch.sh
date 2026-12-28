#!/usr/bin/env bash
# hub-status-fetch copies the session counts of the hub to
# ~/.local/state/hub-status, where greeting reads them.
#
# Usage: hub-status-fetch
#
# A launchd agent runs it every minute (local.hub-status.plist). On a failure
# it keeps the old file. The epoch in that file then gets old and the greeting
# shows the hub as offline.

out=$HOME/.local/state/hub-status
line=$(ssh -o BatchMode=yes -o ConnectTimeout=5 \
  -o ServerAliveInterval=5 -o ServerAliveCountMax=2 hub cat /run/hub-status/status)
[[ $line =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || exit 1
mkdir -p "${out%/*}"
printf '%s\n' "$line" >"$out.tmp" && mv "$out.tmp" "$out"
