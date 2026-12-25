#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REAL_HOME="$HOME"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-linux-test.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT
export HOME="$TMP_ROOT/home"
export XDG_STATE_HOME="$TMP_ROOT/state"
export INSTALLER_STATE_DIR="$TMP_ROOT/state/dotfiles-installer"
export STUB_STATE="$TMP_ROOT/stub-state"
export STUB_LOG="$TMP_ROOT/commands.log"
export LINUX_OS_RELEASE_FILE="$TMP_ROOT/os-release"
mkdir -p "$HOME" "$TMP_ROOT/bin" "$STUB_STATE/fixtures"
[[ "$HOME" != "$REAL_HOME" ]] || { printf 'Refusing real HOME\n' >&2; exit 1; }

write_os_release() {
  local id="$1"
  local like="${2:-}"
  {
    printf 'ID=%s\n' "$id"
    if [[ -n "$like" ]]; then printf 'ID_LIKE=%s\n' "$like"; fi
    printf 'PRETTY_NAME="Test %s"\n' "$id"
  } > "$LINUX_OS_RELEASE_FILE"
}
write_os_release ubuntu debian

make_fixture() {
  local name="$1"
  local binary="$2"
  local version_line="$3"
  local stage="$TMP_ROOT/fixture-$name"
  mkdir -p "$(dirname "$stage/$binary")"
  cat > "$stage/$binary" <<EOF
#!/usr/bin/env bash
printf '%s\n' "$version_line"
exit 0
EOF
  chmod +x "$stage/$binary"
  tar -czf "$STUB_STATE/fixtures/$name.tar.gz" -C "$stage" "$binary"
  linux_sha256_file "$STUB_STATE/fixtures/$name.tar.gz"
}

linux_sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

make_raw_fixture() {
  local asset="$1"
  local version_line="$2"
  local out="$STUB_STATE/fixtures/$asset"
  cat > "$out" <<EOF
#!/usr/bin/env bash
printf '%s\n' "$version_line"
exit 0
EOF
  chmod +x "$out"
  linux_sha256_file "$out"
}

make_pi_fixture() {
  local stage="$TMP_ROOT/fixture-pi"
  mkdir -p "$stage/pi/export-html"
  cat > "$stage/pi/pi" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'pi 1.11.0'
exit 0
EOF
  chmod +x "$stage/pi/pi"
  printf '<!doctype html>\n' > "$stage/pi/export-html/index.html"
  tar -czf "$STUB_STATE/fixtures/pi.tar.gz" -C "$stage" pi
  linux_sha256_file "$STUB_STATE/fixtures/pi.tar.gz"
}

make_deb_fixture() {
  local stage="$TMP_ROOT/fixture-yazi-deb"
  mkdir -p "$stage/DEBIAN" "$stage/usr/bin"
  cat > "$stage/DEBIAN/control" <<'EOF'
Package: yazi
Version: 26.9.1
Architecture: amd64
Maintainer: test <test@example.com>
Description: test fixture
EOF
  cat > "$stage/usr/bin/yazi" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'Yazi 26.9.1'
exit 0
EOF
  cat > "$stage/usr/bin/ya" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'Ya 26.9.1'
exit 0
EOF
  chmod +x "$stage/usr/bin/yazi" "$stage/usr/bin/ya"
  dpkg-deb --build "$stage" "$STUB_STATE/fixtures/yazi.deb" >/dev/null
  linux_sha256_file "$STUB_STATE/fixtures/yazi.deb"
}

export LINUX_TEST_FZF_SHA256="$(make_fixture fzf fzf '0.76.0 (test)')"
export LINUX_TEST_STARSHIP_SHA256="$(make_fixture starship starship 'starship 1.28.1')"
export LINUX_TEST_CC_SWITCH_SHA256="$(make_fixture cc-switch cc-switch 'cc-switch 5.13.0')"
export LINUX_TEST_CODEX_SHA256="$(make_fixture codex codex-x86_64-unknown-linux-musl 'codex 0.180.0')"
export LINUX_TEST_CLAUDE_CODE_SHA256="$(make_fixture claude claude '2.1.358 (Claude Code)')"
export LINUX_TEST_OPENCODE_SHA256="$(make_fixture opencode opencode '2.6.7')"
export LINUX_TEST_PI_SHA256="$(make_pi_fixture)"
export LINUX_TEST_OH_MY_PI_SHA256="$(make_raw_fixture omp-linux-x64 'omp 19.8.14')"
export LINUX_TEST_GH_SHA256="$(make_fixture gh gh_2.108.0_linux_amd64/bin/gh 'gh version 2.108.0')"
export LINUX_TEST_LAZYGIT_SHA256="$(make_fixture lazygit lazygit 'lazygit version 0.68.0')"
export LINUX_TEST_YAZI_SHA256="$(make_deb_fixture)"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
assert_file() { [[ -f "$1" ]] || fail "missing file $1"; }
assert_absent() { [[ ! -e "$1" && ! -L "$1" ]] || fail "expected absent $1"; }
assert_contains() { grep -Fq -- "$2" "$1" || fail "$1 missing <$2>"; }
assert_log_contains() { grep -Fq -- "$1" "$STUB_LOG" || fail "commands.log missing <$1>"; }
assert_log_not_contains() { ! grep -Fq -- "$1" "$STUB_LOG" || fail "commands.log unexpectedly contains <$1>"; }

cat > "$TMP_ROOT/bin/stub" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
name="$(basename "$0")"
printf '%s %s\n' "$name" "$*" >> "$STUB_LOG"
case "$name" in
  uname)
    if [[ "${1:-}" == "-m" ]]; then
      printf '%s\n' "${STUB_UNAME_MACHINE:-x86_64}"
    else
      printf '%s\n' "${STUB_UNAME:-Linux}"
    fi
    ;;
  sudo)
    exec "$@"
    ;;
  apt-get)
    exit 0
    ;;
  chsh)
    [[ "${STUB_ALLOW_CHSH:-0}" == 1 ]] || { printf 'unexpected chsh\n' >&2; exit 99; }
    ;;
  getent)
    printf '%s:x:1000:1000::%s:%s\n' "$(id -un)" "$HOME" "${STUB_LOGIN_SHELL:-/bin/bash}"
    ;;
  zsh)
    if [[ "${1:-}" == "-c" ]]; then
      mkdir -p "$HOME/.zim"
      printf '# init\n' > "$HOME/.zim/init.zsh"
    fi
    ;;
  git)
    if [[ "${1:-}" == clone ]]; then
      for dest in "$@"; do :; done
      mkdir -p "$dest/bin"
      : > "$dest/tpm"
      chmod +x "$dest/tpm"
      cat > "$dest/bin/install_plugins" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
      chmod +x "$dest/bin/install_plugins"
    fi
    ;;
  curl)
    out=""
    url=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -o)
          out="$2"
          shift 2
          ;;
        http*)
          url="$1"
          shift
          ;;
        *)
          shift
          ;;
      esac
    done
    mkdir -p "$(dirname "$out")"
    if [[ -n "${STUB_BAD_DOWNLOAD:-}" && "$url" == *"${STUB_BAD_DOWNLOAD}"* ]]; then
      printf 'corrupt\n' > "$out"
      exit 0
    fi
    case "$url" in
      *fzf-0.76.0-linux_amd64.tar.gz)
        cp "$STUB_STATE/fixtures/fzf.tar.gz" "$out"
        ;;
      *starship-x86_64-unknown-linux-musl.tar.gz)
        cp "$STUB_STATE/fixtures/starship.tar.gz" "$out"
        ;;
      *cc-switch-cli-linux-x64-musl.tar.gz)
        cp "$STUB_STATE/fixtures/cc-switch.tar.gz" "$out"
        ;;
      *codex-x86_64-unknown-linux-musl.tar.gz)
        cp "$STUB_STATE/fixtures/codex.tar.gz" "$out"
        ;;
      *claude-linux-x64.tar.gz)
        cp "$STUB_STATE/fixtures/claude.tar.gz" "$out"
        ;;
      *opencode-linux-x64.tar.gz)
        cp "$STUB_STATE/fixtures/opencode.tar.gz" "$out"
        ;;
      *pi-linux-x64.tar.gz)
        cp "$STUB_STATE/fixtures/pi.tar.gz" "$out"
        ;;
      *omp-linux-x64)
        cp "$STUB_STATE/fixtures/omp-linux-x64" "$out"
        ;;
      *gh_2.108.0_linux_amd64.tar.gz)
        cp "$STUB_STATE/fixtures/gh.tar.gz" "$out"
        ;;
      *lazygit_0.68.0_linux_x86_64.tar.gz)
        cp "$STUB_STATE/fixtures/lazygit.tar.gz" "$out"
        ;;
      *yazi-x86_64-unknown-linux-gnu.deb)
        cp "$STUB_STATE/fixtures/yazi.deb" "$out"
        ;;
      *zimfw.zsh)
        cat > "$out" <<'EOF'
if [[ "${1:-}" == init ]]; then
  mkdir -p "$HOME/.zim"
  printf '# init\n' > "$HOME/.zim/init.zsh"
fi
EOF
        ;;
      *)
        printf 'unexpected curl url: %s\n' "$url" >&2
        exit 1
        ;;
    esac
    ;;
  wget)
    exit 1
    ;;
  tmux)
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
STUB
chmod +x "$TMP_ROOT/bin/stub"
for name in uname sudo apt-get chsh getent zsh git curl wget tmux vim; do
  ln -s stub "$TMP_ROOT/bin/$name"
done
export PATH="$TMP_ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin"

run_installer() { "$ROOT_DIR/linux/install.sh" --no-shell-switch "$@"; }

printf 'case: --list lists linux components\n'
list_output="$("$ROOT_DIR/linux/install.sh" --list)"
for component in git zsh zim tmux fzf starship cc-switch-cli gh yazi vim lazygit codex claude-code opencode pi oh-my-pi; do
  grep -q "^$component	" <<< "$list_output" || fail "--list missing $component"
done

printf 'case: rejects non-Linux hosts\n'
STUB_UNAME=Darwin run_installer --only git >/dev/null 2>&1 && fail 'Darwin accepted'
assert_absent "$INSTALLER_STATE_DIR/runs"

printf 'case: rejects unsupported distributions\n'
write_os_release arch ""
run_installer --only git >/dev/null 2>&1 && fail 'arch accepted'
assert_absent "$INSTALLER_STATE_DIR/runs"
write_os_release ubuntu debian

printf 'case: rejects unknown components\n'
run_installer --only nope >/dev/null 2>&1 && fail 'unknown component accepted'

printf 'case: git installs apt package and verifies\n'
: > "$STUB_LOG"
run_installer --only git >/dev/null
assert_log_contains 'apt-get update'
assert_log_contains 'apt-get install -y --no-install-recommends git'

printf 'case: zsh writes managed loaders\n'
: > "$STUB_LOG"
run_installer --only zsh >/dev/null
assert_file "$HOME/.zshenv"
assert_file "$HOME/.zshrc"
assert_contains "$HOME/.zshenv" 'source ~/.config/zsh/zshenv'
assert_contains "$HOME/.zshrc" 'source ~/.config/zsh/zshrc'

printf 'case: rollback restores the previous loader\n'
printf 'original\n' > "$HOME/.zshrc"
run_installer --only zsh >/dev/null
assert_contains "$HOME/.zshrc" 'config/zsh/zshrc'
"$ROOT_DIR/linux/install.sh" --rollback latest >/dev/null
[[ "$(cat "$HOME/.zshrc")" == original ]] || fail 'rollback did not restore ~/.zshrc'

printf 'case: zim bootstraps and links the shared zimrc\n'
run_installer --only zsh,zim >/dev/null
[[ -L "$HOME/.zimrc" ]] || fail '~/.zimrc is not a symlink'
assert_file "$HOME/.zim/zimfw.zsh"
assert_file "$HOME/.zim/init.zsh"

printf 'case: tmux installs TPM and sources the shared config\n'
: > "$STUB_LOG"
run_installer --only tmux >/dev/null
assert_file "$HOME/.tmux/plugins/tpm/tpm"
assert_file "$HOME/.tmux/plugins/tpm/bin/install_plugins"
assert_contains "$STUB_LOG" 'tmux -L dotfiles-verify'

printf 'case: pinned binaries install to ~/.local/bin\n'
: > "$STUB_LOG"
run_installer --only fzf,starship,cc-switch-cli >/dev/null
for binary in fzf starship cc-switch; do
  assert_file "$HOME/.local/bin/$binary"
  [[ -x "$HOME/.local/bin/$binary" ]] || fail "$binary is not executable"
done
assert_contains "$STUB_LOG" 'fzf-0.76.0-linux_amd64.tar.gz'
assert_contains "$STUB_LOG" 'starship-x86_64-unknown-linux-musl.tar.gz'
assert_contains "$STUB_LOG" 'cc-switch-cli-linux-x64-musl.tar.gz'

printf 'case: AI CLI binaries install and verify\n'
: > "$STUB_LOG"
run_installer --only codex,claude-code,opencode,pi,oh-my-pi >/dev/null
for binary in codex claude opencode omp; do
  assert_file "$HOME/.local/bin/$binary"
  [[ -x "$HOME/.local/bin/$binary" ]] || fail "$binary is not executable"
done
[[ -L "$HOME/.local/bin/pi" ]] || fail 'pi launcher is not a symlink'
assert_file "$HOME/.local/share/pi/pi"
assert_file "$HOME/.local/share/pi/export-html/index.html"
assert_contains "$STUB_LOG" 'codex-x86_64-unknown-linux-musl.tar.gz'
assert_contains "$STUB_LOG" 'claude-linux-x64.tar.gz'
assert_contains "$STUB_LOG" 'opencode-linux-x64.tar.gz'
assert_contains "$STUB_LOG" 'pi-linux-x64.tar.gz'
assert_contains "$STUB_LOG" 'omp-linux-x64'

printf 'case: rollback removes AI CLI binaries, pi directory, and launcher\n'
"$ROOT_DIR/linux/install.sh" --rollback latest >/dev/null
for binary in codex claude opencode pi omp; do
  assert_absent "$HOME/.local/bin/$binary"
done
assert_absent "$HOME/.local/share/pi"

printf 'case: raw binary checksum mismatch aborts before installing\n'
if STUB_BAD_DOWNLOAD=omp-linux-x64 run_installer --only oh-my-pi >/dev/null 2>"$TMP_ROOT/omp-checksum.err"; then
  fail 'raw binary checksum mismatch accepted'
fi
assert_contains "$TMP_ROOT/omp-checksum.err" 'Checksum mismatch'
assert_absent "$HOME/.local/bin/omp"

printf 'case: vim installs apt package and verifies\n'
: > "$STUB_LOG"
run_installer --only vim >/dev/null
assert_log_contains 'apt-get install -y --no-install-recommends vim'

printf 'case: gh, lazygit, and yazi install pinned binaries\n'
: > "$STUB_LOG"
run_installer --only gh,lazygit,yazi >/dev/null
for binary in gh lazygit yazi ya; do
  assert_file "$HOME/.local/bin/$binary"
  [[ -x "$HOME/.local/bin/$binary" ]] || fail "$binary is not executable"
done
assert_contains "$STUB_LOG" 'gh_2.108.0_linux_amd64.tar.gz'
assert_contains "$STUB_LOG" 'lazygit_0.68.0_linux_x86_64.tar.gz'
assert_contains "$STUB_LOG" 'yazi-x86_64-unknown-linux-gnu.deb'

printf 'case: rollback removes gh, lazygit, yazi, and ya\n'
"$ROOT_DIR/linux/install.sh" --rollback latest >/dev/null
for binary in gh lazygit yazi ya; do
  assert_absent "$HOME/.local/bin/$binary"
done

printf 'case: Debian package checksum mismatch aborts before installing\n'
if STUB_BAD_DOWNLOAD=yazi-x86_64-unknown-linux-gnu.deb run_installer --only yazi >/dev/null 2>"$TMP_ROOT/yazi-checksum.err"; then
  fail 'yazi checksum mismatch accepted'
fi
assert_contains "$TMP_ROOT/yazi-checksum.err" 'Checksum mismatch'
assert_absent "$HOME/.local/bin/yazi"
assert_absent "$HOME/.local/bin/ya"

printf 'case: checksum mismatch aborts before installing\n'
rm -f "$HOME/.local/bin/starship"
if STUB_BAD_DOWNLOAD=starship-x86_64-unknown-linux-musl.tar.gz run_installer --only starship >/dev/null 2>"$TMP_ROOT/checksum.err"; then
  fail 'checksum mismatch accepted'
fi
assert_contains "$TMP_ROOT/checksum.err" 'Checksum mismatch'
assert_absent "$HOME/.local/bin/starship"

printf 'case: non-interactive runs never switch the login shell\n'
: > "$STUB_LOG"
STUB_LOGIN_SHELL=/bin/bash run_installer --only zsh >/dev/null
assert_log_not_contains 'chsh'

printf 'case: --switch-shell calls chsh for the zsh path\n'
: > "$STUB_LOG"
STUB_ALLOW_CHSH=1 STUB_LOGIN_SHELL=/bin/bash "$ROOT_DIR/linux/install.sh" --only zsh --switch-shell >/dev/null
assert_log_contains 'chsh -s'
assert_log_contains "$TMP_ROOT/bin/zsh"

printf 'PASS\n'
