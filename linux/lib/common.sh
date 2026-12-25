#!/usr/bin/env bash
set -euo pipefail

: "${CONFIG_REPO:=}"

# shellcheck source=../../scripts/lib/common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/lib/common.sh"

linux_os_release_file() { printf '%s\n' "${LINUX_OS_RELEASE_FILE:-/etc/os-release}"; }

linux_os_release_value() {
  local key="$1"
  local file
  file="$(linux_os_release_file)"
  [[ -r "$file" ]] || return 1
  (
    # shellcheck disable=SC1090
    . "$file" >/dev/null 2>&1 || exit 1
    eval "printf '%s' \"\${${key}:-}\""
  )
}

linux_is_supported_distro() {
  local id like
  id="$(linux_os_release_value ID || true)"
  like="$(linux_os_release_value ID_LIKE || true)"
  case " $id $like " in
    *" ubuntu "*|*" debian "*) return 0 ;;
  esac
  return 1
}

linux_distro_name() {
  local pretty id
  pretty="$(linux_os_release_value PRETTY_NAME || true)"
  id="$(linux_os_release_value ID || true)"
  printf '%s\n' "${pretty:-${id:-unknown}}"
}

linux_is_wsl() {
  [[ -n "${WSL_DISTRO_NAME:-}" ]] && return 0
  grep -qi microsoft /proc/version 2>/dev/null
}

linux_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'x86_64\n' ;;
    aarch64|arm64) printf 'aarch64\n' ;;
    *) die "Unsupported architecture: $(uname -m)" ;;
  esac
}

linux_zsh_path() {
  local zsh_path
  zsh_path="$(command -v zsh 2>/dev/null || true)"
  [[ -n "$zsh_path" ]] || return 1
  printf '%s\n' "$zsh_path"
}

linux_login_shell() {
  local user shell_path
  user="$(id -un)"
  shell_path="$(getent passwd "$user" 2>/dev/null | cut -d: -f7 || true)"
  printf '%s\n' "${shell_path:-${SHELL:-unknown}}"
}

linux_switch_login_shell() {
  local zsh_path login_shell
  zsh_path="$(linux_zsh_path)" || { warn "zsh not found; login shell was not changed"; return 1; }
  login_shell="$(linux_login_shell)"
  if [[ "$login_shell" == "$zsh_path" ]]; then
    log "Login shell already uses zsh: $zsh_path"
    return 0
  fi
  chsh -s "$zsh_path" || { warn "Shell switch failed; run: chsh -s $zsh_path"; return 1; }
  log "Login shell switched to zsh: $zsh_path"
}

linux_download() {
  local url="$1"
  local dest="$2"
  local curl_cmd=""
  local wget_cmd=""
  ensure_dir "$(dirname "$dest")"
  if curl_cmd="$(command_path curl 2>/dev/null)"; then
    "$curl_cmd" -fsSL --retry 3 -o "$dest" "$url"
  elif wget_cmd="$(command_path wget 2>/dev/null)"; then
    "$wget_cmd" -q -O "$dest" "$url"
  else
    die "Neither curl nor wget is available to download: $url"
  fi
}

linux_sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

linux_expected_asset_sha256() {
  # Tests may inject a fixture digest through a named LINUX_TEST_* variable so
  # the verification path still runs offline against generated archives.
  local pinned="$1"
  local override_var="${2:-}"
  if [[ -n "$override_var" && -n "${!override_var:-}" ]]; then
    printf '%s\n' "${!override_var}"
    return 0
  fi
  printf '%s\n' "$pinned"
}

linux_fetch_verified() {
  local url="$1"
  local expected_sha="$2"
  local asset="$3"
  local dest="$4"
  local actual
  linux_download "$url" "$dest"
  actual="$(linux_sha256_file "$dest")"
  if [[ "$actual" != "$expected_sha" ]]; then
    printf '[ERROR] Checksum mismatch for %s: expected %s, got %s\n' "$asset" "$expected_sha" "$actual" >&2
    return 1
  fi
}

linux_install_tarball_binary() {
  local url="$1"
  local expected_sha="$2"
  local asset="$3"
  local binary="$4"
  local member="${5:-$4}"
  local target="$HOME/.local/bin/$binary"
  local tmpdir seq staged

  if [[ -x "$target" ]]; then
    log "$binary already installed: $target"
    return 0
  fi

  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-download.XXXXXX")"
  if ! linux_fetch_verified "$url" "$expected_sha" "$asset" "$tmpdir/$asset"; then
    rm -rf "$tmpdir"
    exit 1
  fi
  tar -xzf "$tmpdir/$asset" -C "$tmpdir"
  if [[ ! -f "$tmpdir/$member" ]]; then
    rm -rf "$tmpdir"
    die "Archive did not contain $member: $asset"
  fi
  ensure_dir "$(dirname "$target")"
  seq="$(transaction_prepare "$target" "$CURRENT_COMPONENT")"
  staged="$target.dotfiles-tmp.$$"
  install -m 0755 "$tmpdir/$member" "$staged"
  mv -f "$staged" "$target"
  transaction_applied "$seq" "$target"
  rm -rf "$tmpdir"
  log "Installed $binary -> $target"
}

linux_install_raw_binary() {
  local url="$1"
  local expected_sha="$2"
  local asset="$3"
  local binary="$4"
  local target="$HOME/.local/bin/$binary"
  local tmpdir seq staged

  if [[ -x "$target" ]]; then
    log "$binary already installed: $target"
    return 0
  fi

  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-download.XXXXXX")"
  if ! linux_fetch_verified "$url" "$expected_sha" "$asset" "$tmpdir/$asset"; then
    rm -rf "$tmpdir"
    exit 1
  fi
  ensure_dir "$(dirname "$target")"
  seq="$(transaction_prepare "$target" "$CURRENT_COMPONENT")"
  staged="$target.dotfiles-tmp.$$"
  install -m 0755 "$tmpdir/$asset" "$staged"
  mv -f "$staged" "$target"
  transaction_applied "$seq" "$target"
  rm -rf "$tmpdir"
  log "Installed $binary -> $target"
}

linux_install_deb_binaries() {
  local url="$1"
  local expected_sha="$2"
  local asset="$3"
  shift 3
  local binaries=("$@")
  local tmpdir seq staged target binary all_installed=1

  [[ ${#binaries[@]} -gt 0 ]] || die "No binaries requested for $asset"
  command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb not found; this installer requires an apt-based distribution"
  for binary in "${binaries[@]}"; do
    [[ -x "$HOME/.local/bin/$binary" ]] || all_installed=0
  done
  if [[ "$all_installed" == 1 ]]; then
    log "${binaries[*]} already installed under $HOME/.local/bin"
    return 0
  fi

  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-download.XXXXXX")"
  if ! linux_fetch_verified "$url" "$expected_sha" "$asset" "$tmpdir/$asset"; then
    rm -rf "$tmpdir"
    exit 1
  fi
  if ! dpkg-deb -x "$tmpdir/$asset" "$tmpdir/extract"; then
    rm -rf "$tmpdir"
    die "Could not extract $asset"
  fi
  for binary in "${binaries[@]}"; do
    if [[ ! -f "$tmpdir/extract/usr/bin/$binary" ]]; then
      rm -rf "$tmpdir"
      die "Debian package did not contain usr/bin/$binary: $asset"
    fi
  done
  ensure_dir "$HOME/.local/bin"
  for binary in "${binaries[@]}"; do
    target="$HOME/.local/bin/$binary"
    seq="$(transaction_prepare "$target" "$CURRENT_COMPONENT")"
    staged="$target.dotfiles-tmp.$$"
    install -m 0755 "$tmpdir/extract/usr/bin/$binary" "$staged"
    mv -f "$staged" "$target"
    transaction_applied "$seq" "$target"
    log "Installed $binary -> $target"
  done
  rm -rf "$tmpdir"
}

linux_install_tarball_app() {
  local url="$1"
  local expected_sha="$2"
  local asset="$3"
  local archive_dir="$4"
  local binary="$5"
  local app_dir="$HOME/.local/share/$archive_dir"
  local target="$HOME/.local/bin/$binary"
  local tmpdir seq

  if [[ -x "$app_dir/$binary" ]]; then
    log "$binary already installed: $app_dir/$binary"
    ensure_symlink "$app_dir/$binary" "$target"
    return 0
  fi

  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-download.XXXXXX")"
  if ! linux_fetch_verified "$url" "$expected_sha" "$asset" "$tmpdir/$asset"; then
    rm -rf "$tmpdir"
    exit 1
  fi
  tar -xzf "$tmpdir/$asset" -C "$tmpdir"
  if [[ ! -x "$tmpdir/$archive_dir/$binary" ]]; then
    rm -rf "$tmpdir"
    die "Archive did not contain executable $archive_dir/$binary: $asset"
  fi
  ensure_dir "$(dirname "$app_dir")"
  seq="$(transaction_prepare "$app_dir" "$CURRENT_COMPONENT")"
  rm -rf "$app_dir"
  mv "$tmpdir/$archive_dir" "$app_dir"
  transaction_applied "$seq" "$app_dir"
  ensure_symlink "$app_dir/$binary" "$target"
  rm -rf "$tmpdir"
  log "Installed $binary -> $target ($app_dir)"
}
