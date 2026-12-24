#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

STARSHIP_VERSION="1.28.1"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="starship-x86_64-unknown-linux-musl.tar.gz"
      sha="e37c84a07c3ed34da273934c2474380ddac1f1c67a6593051e8a938b04e3e168"
      ;;
    aarch64)
      asset="starship-aarch64-unknown-linux-musl.tar.gz"
      sha="d75976c3c9dc52da148657e7615ac04f7aa93ae0c87e5c67cd938e252812bdb4"
      ;;
    *)
      die "Unsupported architecture for starship: $arch"
      ;;
  esac
  url="https://github.com/starship/starship/releases/download/v${STARSHIP_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_STARSHIP_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" starship
}

verify_component() {
  local bin="$HOME/.local/bin/starship"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "starship failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Starship prompt (pinned v%s, installed to ~/.local/bin)\n' "$STARSHIP_VERSION" ;;
  *) die "Unknown subcommand for starship: ${1:-}" ;;
esac
