#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
# shellcheck source=../lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"
initialize_common_state

OH_MY_PI_VERSION="19.8.14"

apply_component() {
  local arch
  local asset
  local sha
  local url
  local expected
  arch="$(linux_arch)"
  case "$arch" in
    x86_64)
      asset="omp-linux-x64"
      sha="91383cac9bee60ff5c4c8434a4121766828c4b1e2639c5ef4e0a85637c6a725a"
      ;;
    aarch64)
      asset="omp-linux-arm64"
      sha="443d295404a20375635343310c8d74aa1edb95f807e10b70ff26416da48a2432"
      ;;
    *)
      die "Unsupported architecture for oh-my-pi: $arch"
      ;;
  esac
  url="https://github.com/can1357/oh-my-pi/releases/download/v${OH_MY_PI_VERSION}/${asset}"
  expected="$(linux_expected_asset_sha256 "$sha" LINUX_TEST_OH_MY_PI_SHA256)"
  linux_install_raw_binary "$url" "$expected" "$asset" omp
}

verify_component() {
  local bin="$HOME/.local/bin/omp"
  [[ -x "$bin" ]] || die "Missing $bin"
  "$bin" --version >/dev/null || die "omp failed to run"
}

case "${1:-}" in
  packages) ;;
  apply) apply_component ;;
  verify) verify_component ;;
  description) printf 'oh-my-pi (pinned v%s, binary: omp, installed to ~/.local/bin)\n' "$OH_MY_PI_VERSION" ;;
  *) die "Unknown subcommand for oh-my-pi: ${1:-}" ;;
esac
