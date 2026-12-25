#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

YAZI_VERSION="26.9.1"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="yazi-x86_64-unknown-linux-gnu.deb"
      sha="331d6247c0a0fd549f14cd599a928a529b8b22eded1bb1f61a518376c7621b45"
      ;;
    aarch64)
      asset="yazi-aarch64-unknown-linux-gnu.deb"
      sha="0384a3b7c28ad6aa05ac1bb434dd4e7594051b6be4a1b07d43ca19a86826a315"
      ;;
    *)
      die "Unsupported architecture for yazi: $arch"
      ;;
  esac
  url="https://github.com/sxyazi/yazi/releases/download/v${YAZI_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_YAZI_SHA256)"
  linux_install_deb_binaries "$url" "$expected" "$asset" yazi ya
}

verify_component() {
  local binary
  local bin
  for binary in yazi ya; do
    bin="$HOME/.local/bin/$binary"
    [[ -x "$bin" ]] || die "Missing $bin"
    "$bin" --version >/dev/null || die "$binary failed to run"
  done
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Yazi file manager and ya CLI (pinned v%s, installed to ~/.local/bin)\n' "$YAZI_VERSION" ;;
  *) die "Unknown subcommand for yazi: ${1:-}" ;;
esac
