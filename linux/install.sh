#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export CONFIG_REPO="$ROOT_DIR"
export INSTALLER_HINT="./linux/install.sh"

# shellcheck source=../scripts/lib/common.sh
source "$ROOT_DIR/scripts/lib/common.sh"
# shellcheck source=lib/common.sh
source "$ROOT_DIR/linux/lib/common.sh"

ALL_COMPONENTS=(git zsh zim tmux fzf starship cc-switch-cli gh yazi vim lazygit codex claude-code opencode pi oh-my-pi)
SELECTED_COMPONENTS=()
SKIP_COMPONENTS=()
NO_SHELL_SWITCH=0
CONFIGURE_ZSH=0
SWITCH_SHELL=0
SHELL_SWITCHED=0
PROMPTED_SHELL_SWITCH=0
ROLLBACK_SELECTOR=""
ROLLBACK_FORCE=0
LIST_COMPONENTS=0
INSTALLER_DEBUG=0
export INSTALLER_DEBUG

usage() {
  cat <<'USAGE'
Usage: ./linux/install.sh [--all] [--only a,b,c] [--skip a,b,c] [--configure-zsh] [--switch-shell] [--no-shell-switch] [--debug] [--list]
       ./linux/install.sh --rollback <latest|run-id|all>
       ./linux/install.sh --rollback-force <latest|run-id|all>
USAGE
}

require_linux() {
  [[ "$(uname -s)" == "Linux" ]] || die "This installer supports Linux only."
}

require_supported_distro() {
  linux_is_supported_distro || die "Unsupported Linux distribution: $(linux_distro_name). This installer targets Ubuntu LTS and Debian-based servers."
}

require_non_root_user() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    die "This installer must be run as a non-root user. Re-run it from your regular user account."
  fi
}

parse_csv_into_array() {
  local csv="$1"
  local item
  local values=()
  IFS=',' read -r -a values <<< "$csv"
  for item in "${values[@]}"; do
    item="$(trim "$item")"
    [[ -n "$item" ]] && printf '%s\n' "$item"
  done
}

component_script() {
  local name="$1"
  printf '%s/linux/components/%s.sh\n' "$ROOT_DIR" "$name"
}

collect_selected_components() {
  local name
  local script
  local filtered=()

  if [[ ${#SELECTED_COMPONENTS[@]} -eq 0 ]]; then
    SELECTED_COMPONENTS=("${ALL_COMPONENTS[@]}")
  fi

  for name in "${SELECTED_COMPONENTS[@]-}"; do
    contains_word "$name" "${ALL_COMPONENTS[@]}" || die "Unknown component: $name"
    if [[ ${#SKIP_COMPONENTS[@]} -gt 0 ]] && contains_word "$name" "${SKIP_COMPONENTS[@]}"; then
      continue
    fi
    script="$(component_script "$name")"
    [[ -x "$script" ]] || die "Missing component script: $script"
    filtered+=("$name")
  done

  if [[ ${#filtered[@]} -eq 0 ]]; then
    SELECTED_COMPONENTS=()
  else
    SELECTED_COMPONENTS=("${filtered[@]}")
  fi
}

list_components() {
  local name
  local script
  local description
  for name in "${ALL_COMPONENTS[@]}"; do
    script="$(component_script "$name")"
    description="$("$script" description 2>/dev/null || true)"
    printf '%s\t%s\n' "$name" "$description"
  done
}

install_packages() {
  local name
  local script
  local package
  local sudo_cmd=""
  local packages=()

  for name in "${SELECTED_COMPONENTS[@]-}"; do
    [[ -n "$name" ]] || continue
    script="$(component_script "$name")"
    while IFS= read -r package; do
      [[ -z "$package" ]] && continue
      append_unique packages "$package"
    done < <("$script" packages)
  done

  if [[ ${#packages[@]} -eq 0 ]]; then
    log "No apt packages to install"
    return 0
  fi

  command -v apt-get >/dev/null 2>&1 || die "apt-get not found; this installer requires an apt-based distribution"
  sudo_cmd="$(command_path sudo 2>/dev/null || true)"
  [[ -n "$sudo_cmd" ]] || die "sudo is required to install apt packages"

  log "Stage: install apt packages: ${packages[*]}"
  "$sudo_cmd" env DEBIAN_FRONTEND=noninteractive apt-get update
  "$sudo_cmd" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
}

apply_components() {
  local name
  local script
  [[ -n "${SELECTED_COMPONENTS[*]-}" ]] || { log "Stage: apply configuration (none)"; return 0; }
  log "Stage: apply configuration"
  for name in "${SELECTED_COMPONENTS[@]-}"; do
    [[ -n "$name" ]] || continue
    script="$(component_script "$name")"
    debug "Apply component: $name ($script)"
    log "Applying component: $name"
    CURRENT_COMPONENT="$name" "$script" apply
  done
}

verify_components() {
  local name
  local script
  [[ -n "${SELECTED_COMPONENTS[*]-}" ]] || { log "Stage: verify configuration (none)"; return 0; }
  log "Stage: verify configuration"
  for name in "${SELECTED_COMPONENTS[@]-}"; do
    [[ -n "$name" ]] || continue
    script="$(component_script "$name")"
    debug "Verify component: $name ($script)"
    log "Verifying component: $name"
    "$script" verify
  done
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all)
      ;;
    --only)
      shift
      [[ $# -gt 0 && -n "$(trim "$1")" ]] || die "--only requires a non-empty value"
      while IFS= read -r item; do
        SELECTED_COMPONENTS+=("$item")
      done < <(parse_csv_into_array "$1")
      ;;
    --skip)
      shift
      [[ $# -gt 0 && -n "$(trim "$1")" ]] || die "--skip requires a non-empty value"
      while IFS= read -r item; do
        SKIP_COMPONENTS+=("$item")
      done < <(parse_csv_into_array "$1")
      ;;
    --configure-zsh)
      CONFIGURE_ZSH=1
      ;;
    --switch-shell)
      SWITCH_SHELL=1
      CONFIGURE_ZSH=1
      ;;
    --no-shell-switch)
      NO_SHELL_SWITCH=1
      ;;
    --list)
      LIST_COMPONENTS=1
      ;;
    --debug)
      INSTALLER_DEBUG=1
      ;;
    --rollback|--rollback-force)
      [[ -z "$ROLLBACK_SELECTOR" ]] || die "Rollback option specified more than once"
      [[ "$1" == "--rollback-force" ]] && ROLLBACK_FORCE=1
      shift
      [[ $# -gt 0 ]] || die "Rollback requires latest, all, or a run ID"
      ROLLBACK_SELECTOR="$1"
      ;;
    --dry-run)
      die "--dry-run is no longer supported. Use tests/linux.sh for safe installer validation."
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
  shift
done

require_linux
initialize_common_state

if [[ "$LIST_COMPONENTS" == "1" ]]; then
  list_components
  exit 0
fi

require_supported_distro

if [[ -n "$ROLLBACK_SELECTOR" ]]; then
  [[ ${#SELECTED_COMPONENTS[@]} -eq 0 && ${#SKIP_COMPONENTS[@]} -eq 0 ]] || die "Rollback cannot be combined with component selection"
  transaction_rollback "$ROLLBACK_SELECTOR" "$ROLLBACK_FORCE"
  exit $?
fi

[[ "$(basename "$ROOT_DIR")" == ".config" ]] || warn "Expected repo root to be named .config, got: $ROOT_DIR"
require_non_root_user
[[ "$SWITCH_SHELL" != "1" || "$NO_SHELL_SWITCH" != "1" ]] || die "--switch-shell cannot be combined with --no-shell-switch"
collect_selected_components
if [[ "$SWITCH_SHELL" == "1" ]] && ! contains_word "zsh" "${SELECTED_COMPONENTS[@]-}"; then
  die "--switch-shell requires the zsh component"
fi

if contains_word "zsh" "${SELECTED_COMPONENTS[@]-}"; then
  login_shell="$(linux_login_shell)"
  log "Current login shell: $login_shell"
  if [[ "$(basename "$login_shell")" != "zsh" && "$SWITCH_SHELL" != "1" && "$NO_SHELL_SWITCH" != "1" && "$CONFIGURE_ZSH" != "1" ]] && has_interactive_terminal; then
    if confirm "Current login shell is $login_shell. Set login shell to zsh with chsh? This does not replace the current shell."; then
      PROMPTED_SHELL_SWITCH=1
    fi
  fi
  if linux_is_wsl; then
    debug "WSL detected: ${WSL_DISTRO_NAME:-unknown}"
  fi
fi

log "Install plan: ${SELECTED_COMPONENTS[*]-none}"
debug "Skipped components: ${SKIP_COMPONENTS[*]-none}"
transaction_start "$(IFS=,; printf '%s' "${SELECTED_COMPONENTS[*]-}")"
debug "Transaction run: $TRANSACTION_RUN_ID"
trap 'transaction_fail $?' ERR INT TERM
install_packages
apply_components
verify_components
if [[ "$SWITCH_SHELL" == "1" || "$PROMPTED_SHELL_SWITCH" == "1" ]] && contains_word "zsh" "${SELECTED_COMPONENTS[@]-}"; then
  if linux_switch_login_shell; then
    SHELL_SWITCHED=1
  else
    warn "Zsh configured but login shell was not changed"
  fi
fi
transaction_set_status completed
trap - ERR INT TERM
log "Install completed (run: $TRANSACTION_RUN_ID)"
if [[ "$SHELL_SWITCHED" == "1" ]]; then
  log "Open a new terminal or run: exec zsh -l"
fi
