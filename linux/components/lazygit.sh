#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

LAZYGIT_VERSION="0.68.0"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="lazygit_${LAZYGIT_VERSION}_linux_x86_64.tar.gz"
      sha="a6d8b2b1e193f5a51cd69d7f33009d38842e57740a38099deb0a2865cd7c58a4"
      ;;
    aarch64)
      asset="lazygit_${LAZYGIT_VERSION}_linux_arm64.tar.gz"
      sha="13b33efd07da18bb72728c794aafbcd5a5f6dd21ad427a235e4edf161660ccce"
      ;;
    *)
      die "Unsupported architecture for lazygit: $arch"
      ;;
  esac
  url="https://github.com/jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_LAZYGIT_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" lazygit
}

verify_component() {
  local bin="$HOME/.local/bin/lazygit"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "lazygit failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'lazygit terminal UI (pinned v%s, installed to ~/.local/bin)\n' "$LAZYGIT_VERSION" ;;
  *) die "Unknown subcommand for lazygit: ${1:-}" ;;
esac
