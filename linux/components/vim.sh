#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

verify_component() {
  ensure_command_available vim
}

case "${1:-}" in
  packages) printf 'vim\n' ;;
  apply) : ;;
  verify) verify_component ;;
  description) printf 'Vim editor (apt package)\n' ;;
  *) die "Unknown subcommand for vim: ${1:-}" ;;
esac
