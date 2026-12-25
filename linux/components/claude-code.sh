#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

CLAUDE_CODE_VERSION="2.1.358"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="claude-linux-x64.tar.gz"
      sha="cbf003942505c24e9974011e5b06e8228db7fda790ec46d0853a9ddddd59a476"
      ;;
    aarch64)
      asset="claude-linux-arm64.tar.gz"
      sha="8c9d329420ad10ea5086dabec1edccaa18233c9fdcc76b61c575c499fcc23f97"
      ;;
    *)
      die "Unsupported architecture for claude-code: $arch"
      ;;
  esac
  url="https://github.com/anthropics/claude-code/releases/download/v${CLAUDE_CODE_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_CLAUDE_CODE_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" claude
}

verify_component() {
  local bin="$HOME/.local/bin/claude"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "claude failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Claude Code (pinned v%s, installed to ~/.local/bin)\n' "$CLAUDE_CODE_VERSION" ;;
  *) die "Unknown subcommand for claude-code: ${1:-}" ;;
esac
