#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

GH_VERSION="2.108.0"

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
      asset="gh_${GH_VERSION}_linux_amd64.tar.gz"
      member="gh_${GH_VERSION}_linux_amd64/bin/gh"
      sha="09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e"
      ;;
    aarch64)
      asset="gh_${GH_VERSION}_linux_arm64.tar.gz"
      member="gh_${GH_VERSION}_linux_arm64/bin/gh"
      sha="46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02"
      ;;
    *)
      die "Unsupported architecture for gh: $arch"
      ;;
  esac
  url="https://github.com/cli/cli/releases/download/v${GH_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_GH_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" gh "$member"
}

verify_component() {
  local bin="$HOME/.local/bin/gh"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "gh failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'GitHub CLI (pinned v%s, installed to ~/.local/bin)\n' "$GH_VERSION" ;;
  *) die "Unknown subcommand for gh: ${1:-}" ;;
esac
