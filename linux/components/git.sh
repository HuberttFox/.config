#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

verify_component() {
  require_repo_file "git/config"
  ensure_command_available git
}

case "${1:-}" in
  packages) printf 'git\n' ;;
  apply) : ;;
  verify) verify_component ;;
  description) printf 'Git and the shared repository git configuration\n' ;;
  *) die "Unknown subcommand for git: ${1:-}" ;;
esac
