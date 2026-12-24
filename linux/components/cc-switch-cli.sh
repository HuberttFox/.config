#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

CC_SWITCH_CLI_VERSION="5.13.0"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="cc-switch-cli-linux-x64-musl.tar.gz"
      sha="ab7445fd71fff0f61a52356e87f198d5f1aaab6da6dd28eaf9cc7f68118bcf71"
      ;;
    aarch64)
      asset="cc-switch-cli-linux-arm64-musl.tar.gz"
      sha="56ba6479c66078685d1cb23ac10c71fe44141c02cf84083fb0d0bd1ab5079e35"
      ;;
    *)
      die "Unsupported architecture for cc-switch-cli: $arch"
      ;;
  esac
  url="https://github.com/SaladDay/cc-switch-cli/releases/download/v${CC_SWITCH_CLI_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_CC_SWITCH_SHA256)"
  linux_install_tarball_binary "$url" "$expected" "$asset" cc-switch
}

verify_component() {
  local bin="$HOME/.local/bin/cc-switch"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "cc-switch failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'CC-Switch CLI (SaladDay fork, pinned v%s, binary: cc-switch)\n' "$CC_SWITCH_CLI_VERSION" ;;
  *) die "Unknown subcommand for cc-switch-cli: ${1:-}" ;;
esac
