#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

apply_component() {
  require_repo_file "zsh/zshrc"
  require_repo_file "zsh/zshenv"

  write_managed_file "$HOME/.zshenv" <<'MANAGED'
if [[ -f ~/.config/zsh/zshenv ]]; then
  source ~/.config/zsh/zshenv
fi
MANAGED

  write_managed_file "$HOME/.zshrc" <<'MANAGED'
if [[ -f ~/.config/zsh/zshrc ]]; then
  source ~/.config/zsh/zshrc
fi
MANAGED
}

verify_component() {
  linux_zsh_path >/dev/null || die "Missing zsh in PATH"
  [[ -f "$HOME/.zshenv" ]] || die "Missing ~/.zshenv"
  [[ -f "$HOME/.zshrc" ]] || die "Missing ~/.zshrc"
}

case "${1:-}" in
  packages) printf 'zsh\n' ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Zsh shell with managed XDG loader files\n' ;;
  *) die "Unknown subcommand for zsh: ${1:-}" ;;
esac
