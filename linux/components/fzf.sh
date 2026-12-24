#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

FZF_VERSION="0.76.0"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="fzf-${FZF_VERSION}-linux_amd64.tar.gz"
      sha="7eb7b8db41cd3d996979cc816e79221613aa841ab895943b4156fca44177d4a5"
      ;;
    aarch64)
      asset="fzf-${FZF_VERSION}-linux_arm64.tar.gz"
      sha="1c392676742a34bbadbfd8d8b5223836016a6da9afdc35e6785e32d57d5e85b4"
      ;;
    *)
      die "Unsupported architecture for fzf: $arch"
      ;;
  esac
  url="https://github.com/junegunn/fzf/releases/download/v${FZF_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_FZF_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" fzf
}

verify_component() {
  local bin="$HOME/.local/bin/fzf"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "fzf failed to run"
  "$bin" --zsh >/dev/null 2>&1 || die "fzf does not support --zsh (requires >= 0.48)"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'fzf fuzzy finder (pinned v%s, installed to ~/.local/bin)\n' "$FZF_VERSION" ;;
  *) die "Unknown subcommand for fzf: ${1:-}" ;;
esac
