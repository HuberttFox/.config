# Linux and WSL Server Setup

**English** | [简体中文](linux.zh-CN.md)

[`linux/install.sh`](../linux/) manages Ubuntu LTS / Debian servers and WSL2 Ubuntu LTS. It is server-only: no desktop environments, GUI apps, input methods, fonts, or WSLg packages. The macOS installer (`install.sh`) and Windows entrypoints (`windows-bootstrap/`, `windows/`) stay separate and are not routed through this script.

## Quickstart

```bash
# Root dispatcher: detects Linux/WSL and runs this installer (same arguments)
./bootstrap.sh

# Install all components (server shell environment, dev CLIs, cc-switch CLI, AI coding CLIs)
./linux/install.sh

# Selected components
./linux/install.sh --only git,zsh,zim,tmux,fzf,starship,cc-switch-cli,gh,yazi,vim,lazygit,codex,claude-code,opencode,pi,oh-my-pi

# List components
./linux/install.sh --list

# Automation-safe: never prompt or change the login shell
./linux/install.sh --no-shell-switch

# Roll back the latest install
./linux/install.sh --rollback latest
```

Run as a regular user (not root); apt packages are installed with `sudo apt-get`. The pipeline is apt packages → apply configuration → verify, journaling every file, symlink, and installed binary in the same transaction layout as the macOS installer (`~/.local/state/dotfiles-installer/runs/<run-id>`).

## Components

| Component | apt packages | Installed artifacts / actions | Verification |
| --- | --- | --- | --- |
| `git` | `git` | shared repository git config | repo file present, `git` in PATH |
| `zsh` | `zsh` | managed `~/.zshenv` / `~/.zshrc` loaders for `~/.config/zsh/*` | `zsh` in PATH and both loaders exist |
| `zim` | — | `~/.zimrc` symlink, zimfw bootstrap into `~/.zim` | `~/.zim/zimfw.zsh`, `~/.zim/init.zsh`, `~/.zimrc` symlink |
| `tmux` | `tmux` | TPM cloned to `~/.tmux/plugins/tpm`, plugin install | TPM files and `tmux` sources `tmux/tmux.conf` |
| `fzf` | — | pinned `v0.76.0` binary → `~/.local/bin/fzf` | `fzf --version`, `fzf --zsh` |
| `starship` | — | pinned `v1.28.1` musl binary → `~/.local/bin/starship` | `starship --version` |
| `cc-switch-cli` | — | pinned `v5.13.0` musl binary → `~/.local/bin/cc-switch` | `cc-switch --version` |
| `gh` | — | pinned `v2.108.0` binary → `~/.local/bin/gh` | `gh --version` |
| `yazi` | — | pinned `v26.9.1` Debian package extracted with `dpkg-deb` → `~/.local/bin/yazi` and `~/.local/bin/ya` | `yazi --version`, `ya --version` |
| `vim` | `vim` | apt package | `vim` in PATH |
| `lazygit` | — | pinned `v0.68.0` binary → `~/.local/bin/lazygit` | `lazygit --version` |
| `codex` | — | pinned `v0.180.0` musl binary → `~/.local/bin/codex` | `codex --version` |
| `claude-code` | — | pinned `v2.1.358` binary → `~/.local/bin/claude` | `claude --version` |
| `opencode` | — | pinned `v2.6.7` binary → `~/.local/bin/opencode` | `opencode --version` |
| `pi` | — | pinned `v1.11.0` app archive → `~/.local/share/pi`, launcher symlink `~/.local/bin/pi` | `pi --version`, app assets present |
| `oh-my-pi` | — | pinned `v19.8.14` binary → `~/.local/bin/omp` | `omp --version` |

Ubuntu 24.04 ships fzf 0.44, which predates `fzf --zsh` (requires >= 0.48); the repo's `zsh/fzf.zsh` relies on it, so fzf is installed from the pinned GitHub release instead of apt.

The AI coding CLIs are pinned GitHub releases. Authentication, provider configuration, and runtime state stay user-managed; the installer writes no agent config or credentials.

`yazi` is published as a Debian package asset; the installer extracts it with `dpkg-deb` (shipped with apt) and installs both `yazi` and its `ya` companion CLI under `~/.local/bin`.

## Pinned downloads

Every download is verified against an embedded SHA-256 before it is installed; both x86_64 and aarch64 assets are pinned. Binary tarballs and yazi's Debian package are extracted and installed under `~/.local/bin`; the Pi tarball is unpacked as its full `pi/` app directory under `~/.local/share/pi` with a launcher symlink.

| Component | Release | Assets | SHA-256 |
| --- | --- | --- | --- |
| `fzf` | `v0.76.0` (`junegunn/fzf`) | `fzf-0.76.0-linux_amd64.tar.gz` / `-linux_arm64.tar.gz` | `7eb7b8db41cd3d996979cc816e79221613aa841ab895943b4156fca44177d4a5` / `1c392676742a34bbadbfd8d8b5223836016a6da9afdc35e6785e32d57d5e85b4` |
| `starship` | `v1.28.1` (`starship/starship`) | `starship-x86_64-unknown-linux-musl.tar.gz` / `starship-aarch64-unknown-linux-musl.tar.gz` | `e37c84a07c3ed34da273934c2474380ddac1f1c67a6593051e8a938b04e3e168` / `d75976c3c9dc52da148657e7615ac04f7aa93ae0c87e5c67cd938e252812bdb4` |
| `cc-switch-cli` | `v5.13.0` (`SaladDay/cc-switch-cli`) | `cc-switch-cli-linux-x64-musl.tar.gz` / `-arm64-musl.tar.gz` | `ab7445fd71fff0f61a52356e87f198d5f1aaab6da6dd28eaf9cc7f68118bcf71` / `56ba6479c66078685d1cb23ac10c71fe44141c02cf84083fb0d0bd1ab5079e35` |
| `gh` | `v2.108.0` (`cli/cli`) | `gh_2.108.0_linux_amd64.tar.gz` / `gh_2.108.0_linux_arm64.tar.gz` | `09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e` / `46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02` |
| `yazi` | `v26.9.1` (`sxyazi/yazi`) | `yazi-x86_64-unknown-linux-gnu.deb` / `yazi-aarch64-unknown-linux-gnu.deb` | `331d6247c0a0fd549f14cd599a928a529b8b22eded1bb1f61a518376c7621b45` / `0384a3b7c28ad6aa05ac1bb434dd4e7594051b6be4a1b07d43ca19a86826a315` |
| `lazygit` | `v0.68.0` (`jesseduffield/lazygit`) | `lazygit_0.68.0_linux_x86_64.tar.gz` / `lazygit_0.68.0_linux_arm64.tar.gz` | `a6d8b2b1e193f5a51cd69d7f33009d38842e57740a38099deb0a2865cd7c58a4` / `13b33efd07da18bb72728c794aafbcd5a5f6dd21ad427a235e4edf161660ccce` |
| `codex` | `rust-v0.180.0` (`openai/codex`) | `codex-x86_64-unknown-linux-musl.tar.gz` / `codex-aarch64-unknown-linux-musl.tar.gz` | `5e71d014a798f154f0bf569f7b3b580b6506ddc3981fadbe8c7947c9bb8ea008` / `4ed8e88d543f90fb5d695303f739f3ec50a515cf1d8cf04f6c24e3d5c9b7409c` |
| `claude-code` | `v2.1.358` (`anthropics/claude-code`) | `claude-linux-x64.tar.gz` / `claude-linux-arm64.tar.gz` | `cbf003942505c24e9974011e5b06e8228db7fda790ec46d0853a9ddddd59a476` / `8c9d329420ad10ea5086dabec1edccaa18233c9fdcc76b61c575c499fcc23f97` |
| `opencode` | `v2.6.7` (`anomalyco/opencode`) | `opencode-linux-x64.tar.gz` / `opencode-linux-arm64.tar.gz` | `528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217` / `0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184` |
| `pi` | `v1.11.0` (`earendil-works/pi`) | `pi-linux-x64.tar.gz` / `pi-linux-arm64.tar.gz` | `347e2f9f2a33eca08b60587e227ea9262772bf1f344708a9b7fc31f7d2bcb6ba` / `d13dfb0ea87bbac2b740b7a290e44aeded314aef8376a709cb01254528186ca9` |
| `oh-my-pi` | `v19.8.14` (`can1357/oh-my-pi`) | `omp-linux-x64` / `omp-linux-arm64` | `91383cac9bee60ff5c4c8434a4121766828c4b1e2639c5ef4e0a85637c6a725a` / `443d295404a20375635343310c8d74aa1edb95f807e10b70ff26416da48a2432` |

## cc-switch CLI

Upstream `farion1231/cc-switch` is a desktop GUI application; Linux servers use the community CLI fork [`SaladDay/cc-switch-cli`](https://github.com/SaladDay/cc-switch-cli) (MIT, Rust, binary name `cc-switch`). It switches provider configurations for Claude Code, Codex, Gemini CLI, OpenCode, and Pi. Its state and credentials live under `~/.cc-switch/` (SQLite + skills), which stays out of the repository and is not committed. Shell completions: `cc-switch completions install --activate`.

The macOS `ccswitch` component installs the upstream GUI cask; it is a different product from the Linux CLI component.

## Login shell

When the `zsh` component is selected and the login shell is not zsh:

- interactive runs prompt before running `chsh -s <zsh>`
- `--switch-shell` runs `chsh -s <zsh>` without prompting
- `--no-shell-switch` and non-interactive runs never change the login shell
- `--configure-zsh` writes the zsh loaders without switching

`chsh` may ask for your password; the current session is not replaced.

## WSL notes

WSL2 Ubuntu is treated as a Linux server. The installer detects WSL but currently writes no Windows interop configuration. Recommended host settings, applied manually outside this installer:

- `/etc/wsl.conf`: `[boot]` `systemd=true`; consider `[interop]` `appendWindowsPath=false` to keep Windows PATH entries (git/python/node) out of the shell, exposing only the wrappers you need
- keep repositories and dotfiles on the Linux filesystem (`~/`), not `/mnt/c` or `/mnt/d` (performance, permissions, CRLF)
- tmux clipboard helpers use `pbcopy` on macOS, `wl-copy`/`xclip` on Linux desktops, and `clip.exe`/`powershell.exe` under WSL; without a clipboard helper copy-mode still keeps the tmux buffer

## Validation

`./tests/linux.sh` runs in a temporary HOME with stubbed `apt-get`, `sudo`, `chsh`, `getent`, `zsh`, `git`, `curl`, `wget`, and `tmux`. It never invokes apt, sudo, network access, or `chsh` for real. Coverage: component selection, non-Linux and unsupported-distribution rejection, apt invocation, managed loader writes, rollback, zim/tmux bootstrap, pinned binary downloads (including archive renaming, app-directory installation, raw binary installation, Debian package extraction, and checksum-mismatch failures), and login-shell switching.

The sandbox suite does not certify real-host installation; validate those on the target host separately.

### WSL2 acceptance record (2026-12-24)

A disposable instance was created from the official image (`wsl --install -d Ubuntu-24.04 --no-launch --web-download`; WSL 2.7.12, Ubuntu 24.04.5 LTS, kernel `6.18.33.2-microsoft-standard-WSL2`), a non-root `tester` user was created, and the repository at `c3c34a1` was copied to `~/.config`. Running `./linux/install.sh --no-shell-switch` completed every stage:

- apt installed `git`, `zsh`, and `tmux`
- `zim` cloned its 13 configured modules and generated `~/.zim/init.zsh`
- `tmux` cloned TPM and installed plugins; `verify` sourced `tmux/tmux.conf` in a throwaway server
- `fzf` 0.76.0, `starship` 1.28.1, and `cc-switch` 5.13.0 were downloaded, SHA-256 verified, and installed to `~/.local/bin`
- `zsh -ic` loaded the managed loaders and confirmed `fzf --zsh` and `starship init zsh` work; the first start printed a pre-existing zim completion-order warning (non-fatal)
- a second run reported the already-installed binaries and finished idempotently
- `--rollback <first-run-id>` removed the managed loaders, `~/.local/bin` binaries, `~/.zimrc` symlink, and TPM directory

The disposable distribution was unregistered (`wsl --unregister Ubuntu-24.04`) after the test. This certifies only the tested WSL2 path; bare-metal Ubuntu/Debian hosts remain unverified.

The AI CLI components (`codex`, `claude-code`, `opencode`, `pi`, `oh-my-pi`) and the later `gh`, `yazi`, `vim`, and `lazygit` components were added after this acceptance run. They are covered by the sandbox suite only; no live WSL2 or bare-metal acceptance has been recorded for them yet.
