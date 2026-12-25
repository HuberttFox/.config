#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

OPENCODE_VERSION="2.6.7"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="opencode-linux-x64.tar.gz"
      sha="528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217"
      ;;
    aarch64)
      asset="opencode-linux-arm64.tar.gz"
      sha="0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184"
      ;;
    *)
      die "Unsupported architecture for opencode: $arch"
      ;;
  esac
  url="https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_OPENCODE_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" opencode
}

verify_component() {
  local bin="$HOME/.local/bin/opencode"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "opencode failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'OpenCode CLI (pinned v%s, installed to ~/.local/bin)\n' "$OPENCODE_VERSION" ;;
  *) die "Unknown subcommand for opencode: ${1:-}" ;;
esac
