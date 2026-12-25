#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
source "$ROOT_DIR/scripts/lib/common.sh"
initialize_common_state

apply_component() {
  log "oh-my-pi has no repository-managed configuration"
}

verify_component() {
  ensure_command_available omp
}

case "${1:-}" in
  formulae) printf '%s\n' omp ;;
  taps) printf '%s\n' can1357/tap ;;
  casks) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  *) die "Unknown subcommand for oh-my-pi: ${1:-}" ;;
esac
