#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

PI_VERSION="1.11.0"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="pi-linux-x64.tar.gz"
      sha="347e2f9f2a33eca08b60587e227ea9262772bf1f344708a9b7fc31f7d2bcb6ba"
      ;;
    aarch64)
      asset="pi-linux-arm64.tar.gz"
      sha="d13dfb0ea87bbac2b740b7a290e44aeded314aef8376a709cb01254528186ca9"
      ;;
    *)
      die "Unsupported architecture for pi: $arch"
      ;;
  esac
  url="https://github.com/earendil-works/pi/releases/download/v${PI_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_PI_SHA256)"
  linux_install_tarball_app "$url" "$expected" "$asset" pi pi
}

verify_component() {
  local bin="$HOME/.local/bin/pi"
  local app_dir="$HOME/.local/share/pi"
  [[ -L "$bin" ]] || die "Missing symlink $bin"
  [[ -x "$app_dir/pi" ]] || die "Missing $app_dir/pi"
  [[ -d "$app_dir/export-html" ]] || die "Missing $app_dir/export-html"
  "$bin" --version >/dev/null || die "pi failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Pi coding agent (pinned v%s, ~/.local/share/pi + ~/.local/bin/pi)\n' "$PI_VERSION" ;;
  *) die "Unknown subcommand for pi: ${1:-}" ;;
esac
