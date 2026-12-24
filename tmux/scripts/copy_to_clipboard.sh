#!/usr/bin/env bash
set -euo pipefail

content=$(tr -d '\r')
tmux set-buffer -w -- "$content"

if command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$content" | pbcopy
elif command -v wl-copy >/dev/null 2>&1; then
  printf '%s' "$content" | wl-copy
elif command -v xclip >/dev/null 2>&1; then
  printf '%s' "$content" | xclip -selection clipboard
elif command -v clip.exe >/dev/null 2>&1; then
  printf '%s' "$content" | clip.exe
else
  printf 'No clipboard helper found; kept tmux buffer only\n' >&2
fi
