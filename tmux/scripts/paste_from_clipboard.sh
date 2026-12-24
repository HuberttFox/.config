#!/usr/bin/env bash
set -euo pipefail

if command -v pbpaste >/dev/null 2>&1; then
  content=$(pbpaste | tr -d '\r')
elif command -v wl-paste >/dev/null 2>&1; then
  content=$(wl-paste --no-newline | tr -d '\r')
elif command -v xclip >/dev/null 2>&1; then
  content=$(xclip -o -selection clipboard | tr -d '\r')
elif command -v powershell.exe >/dev/null 2>&1; then
  content=$(powershell.exe -NoProfile -Command Get-Clipboard | tr -d '\r')
else
  printf 'No clipboard helper found\n' >&2
  exit 1
fi
[[ -n "$content" ]] || exit 0

tmux set-buffer -- "$content"
tmux paste-buffer -p -d
