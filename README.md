# dotfiles bootstrap

**English** | [简体中文](README.zh-CN.md)

macOS bootstrap repository intended to live at `~/.config`. `install.sh` manages Homebrew packages plus repository-owned configuration for shell, terminal, and development CLI tools. Separate platform flows live under [`windows-bootstrap/`](windows-bootstrap/) (unattended Windows 11 bootstrap), [`windows/`](windows/) (RIME profile deployment), and [`linux/`](linux/) (server-only Ubuntu LTS/Debian and WSL2 Ubuntu); none of them run through `install.sh`. See [docs](docs/) for details.

## Quickstart

```bash
# Install all retained components
./install.sh

# Selected components
./install.sh --only zsh,tmux,fzf

# Exclude components
./install.sh --skip tmux,yazi

# AI coding agents only
./install.sh --only opencode,codex,claude-code,pi,oh-my-pi

# Automation-safe: never prompt or change login shell
./install.sh --no-shell-switch

# Roll back the latest install
./install.sh --rollback latest
```

Installer runs `install packages → apply configuration → verify`, journaling every file and symlink change in a transaction. See [docs/architecture.md](docs/architecture.md) for the full pipeline and rollback semantics.

## Entry points

Three equivalent root dispatchers detect the current platform and call the matching installer; run whichever matches your shell:

| Script | Run from | Dispatch |
| --- | --- | --- |
| [`bootstrap.sh`](bootstrap.sh) | macOS/Linux/WSL shells, Windows Git Bash/MSYS2/Cygwin | macOS → `install.sh`; Linux/WSL → `linux/install.sh`; Windows shell → `windows-bootstrap/install.ps1` |
| [`bootstrap.cmd`](bootstrap.cmd) | Windows cmd / Explorer / PowerShell | → `windows-bootstrap/install.ps1` (prefers `pwsh.exe`, falls back to `powershell.exe`) |
| [`bootstrap.ps1`](bootstrap.ps1) | Windows PowerShell 5.1/7; PowerShell 7 on macOS/Linux | same routing as `bootstrap.sh` |

Arguments are forwarded unchanged, e.g. `./bootstrap.sh --no-shell-switch`, `bootstrap.cmd -Profile Optional -OptionalItem 'Node.js LTS'`, or `pwsh -File ./bootstrap.ps1 -Profile Base`.

## Windows

Windows 11 x64 has two separate entrypoints, neither routed through `install.sh`:

- [`windows-bootstrap/install.ps1`](windows-bootstrap/) — unattended full bootstrap: preflight, WinGet packages, WSL 2 + Ubuntu LTS, pinned JetBrains Mono Nerd Font, managed PowerShell profiles, and the RIME step, with `Run`/`Resume`/`Verify`/`Report`/`CleanupFailed`/`DryRun`. Supports Windows PowerShell 5.1 and PowerShell 7. A `-ExecutionPolicy Bypass` launcher is provided as [`install.cmd`](windows-bootstrap/install.cmd). Mutating operations request UAC elevation automatically when the window is not elevated; `-DryRun` and `-Report` never elevate. Each component prints `[i/N] name - status (duration)` lines plus a `Write-Progress` bar, and long child output streams into `logs\bootstrap.log` (`-Quiet`/`-NoProgress` tone it down; `-PassThru` keeps stdout JSON-only). When a fixed `D:` drive with enough free space exists, packages that declare an install location are attempted there via WinGet `--location` and the report records the actual location.

```powershell
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1
```

Or use [`windows-bootstrap/install.cmd`](windows-bootstrap/install.cmd), which starts the same script with `-ExecutionPolicy Bypass` and needs no policy change. Run it from an elevated terminal for install/resume/cleanup.

- [`windows/install.ps1`](windows/) — PowerShell 7 x64 RIME profile deployment: three isolated profiles, fixed `RimeConfig` Junction selector, and Raycast wrappers.

```powershell
pwsh.exe -NoProfile -File .\windows\install.ps1
```

From Windows Git Bash/MSYS2/Cygwin, [`bootstrap.sh`](bootstrap.sh) forwards to the full Windows bootstrap (`windows-bootstrap/install.ps1`, PowerShell 7 or Windows PowerShell 5.1); [`bootstrap.cmd`](bootstrap.cmd) and [`bootstrap.ps1`](bootstrap.ps1) are the native Windows entries; on macOS it delegates to `install.sh` and on Linux/WSL to `linux/install.sh`. The RIME-only entry stays available as `windows/install.ps1`.

See the [Windows bootstrap guide](windows-bootstrap/README.md), the [built-in package reference](docs/windows-bootstrap-packages.md), the [restricted extension guide](docs/windows-bootstrap-extensions.md), the [Windows RIME guide](windows/README.md), and the [native acceptance evidence](docs/handoff-windows-rime-native-acceptance-evidence.md). Portable tests do not certify Windows-native Registry, ACL, Junction, Weasel, process-isolation, reparse-race, or Raycast behavior.

## Linux / WSL

[`linux/install.sh`](linux/) manages Ubuntu LTS/Debian servers and WSL2 Ubuntu LTS. It is server-only: no desktop environments, GUI apps, input methods, or fonts.

```bash
./linux/install.sh                      # base shell environment + dev CLIs + cc-switch CLI + AI coding CLIs
./linux/install.sh --only git,zsh,zim,tmux,fzf,starship,cc-switch-cli,gh,yazi,vim,lazygit,codex,claude-code,opencode,pi,oh-my-pi
./linux/install.sh --list
./linux/install.sh --no-shell-switch
./linux/install.sh --rollback latest
```

Third-party binaries that apt does not ship (fzf, starship, cc-switch-cli, gh, yazi, lazygit, codex, claude-code, opencode, pi, oh-my-pi) are pinned by version and SHA-256 and installed to `~/.local/bin`; Pi keeps its app directory under `~/.local/share/pi`. See the [Linux and WSL guide](docs/linux.md) for components, pinned hashes, login-shell behavior, and WSL notes.

## Components

| Group | Components |
| --- | --- |
| Shell | `git`, `zsh`, `zim`, `fzf`, `starship`, `tmux` |
| Development CLI | `lazygit`, `vim`, `yazi`, `mole`, `gh` |
| AI coding agents | `opencode`, `codex`, `claude-code`, `pi`, `oh-my-pi` |
| Application | `ccswitch` |

Full per-component reference (formulae, taps, casks, apply/verify behavior): [docs/components.md](docs/components.md).

## Documentation

- [docs/](docs/) — index
- [Architecture](docs/architecture.md) — installer pipeline, component model, transactions, Zsh policy
- [Components](docs/components.md) — per-component package and config reference
- [Development](docs/development.md) — setup, validation, bash style, component authoring
- [Troubleshooting](docs/troubleshooting.md) — common failures and fixes
- [Secrets](docs/secrets.md) — `.env` contract, renderer, security rules
- [Windows bootstrap](windows-bootstrap/README.md) — unattended Windows 11 entry, lifecycle state machine, and recovery semantics
- [Windows bootstrap extensions](docs/windows-bootstrap-extensions.md) — restricted external manifests, plan approval, and protected UAC/Resume provenance
- [Windows RIME](windows/README.md) — separate Windows 11/PowerShell 7 x64 profile deployment and native acceptance boundary
- [Linux and WSL](docs/linux.md) — server-only Ubuntu LTS/Debian and WSL2 installer: components, pinned downloads, login-shell policy, validation
- [Native acceptance evidence](docs/handoff-windows-rime-native-acceptance-evidence.md) — what passed, is blocked, or is unverified on the disposable Windows 11 guest

## License

MIT

## Contacts

- GitHub: [HuberttFox/.config](https://github.com/HuberttFox/.config)
