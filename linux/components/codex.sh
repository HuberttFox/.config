#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

CODEX_VERSION="0.180.0"

apply_component() {
  local arch
  local asset
  local member
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="codex-x86_64-unknown-linux-musl.tar.gz"
      member="codex-x86_64-unknown-linux-musl"
      sha="5e71d014a798f154f0bf569f7b3b580b6506ddc3981fadbe8c7947c9bb8ea008"
      ;;
    aarch64)
      asset="codex-aarch64-unknown-linux-musl.tar.gz"
      member="codex-aarch64-unknown-linux-musl"
      sha="4ed8e88d543f90fb5d695303f739f3ec50a515cf1d8cf04f6c24e3d5c9b7409c"
      ;;
    *)
      die "Unsupported architecture for codex: $arch"
      ;;
  esac
  url="https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_CODEX_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" codex "$member"
}

verify_component() {
  local bin="$HOME/.local/bin/codex"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "codex failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'Codex CLI (pinned v%s, installed to ~/.local/bin)\n' "$CODEX_VERSION" ;;
  *) die "Unknown subcommand for codex: ${1:-}" ;;
esac
