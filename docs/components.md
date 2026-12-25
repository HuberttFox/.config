# Components Reference

**English** | [简体中文](components.zh-CN.md)

Per-component reference for all 17 installer components. Each component script implements a subset of `formulae`, `taps`, `casks`, `apply`, `verify`. See [Architecture](architecture.md) for the component model.

## Summary

| Component | Formula | Tap / Cask | Apply behavior | Verify |
| --- | --- | --- | --- | --- |
| `git` | `git` | — | Removes legacy `~/.gitconfig` loader if exact match | `git` available |
| `zsh` | — | — | Writes `~/.zshenv`, `~/.zshrc` loader files | `/bin/zsh` + loader files |
| `zim` | — | — | Symlinks `~/.zimrc`, installs zimfw + init | zimfw, init, `.zimrc` symlink |
| `fzf` | `fzf` | — | Requires `zsh/fzf.zsh` | `fzf` available |
| `starship` | `starship` | — | No-op | `starship` available |
| `tmux` | `tmux` | — | Clones TPM, installs plugins, removes legacy loader | TPM + config sources |
| `lazygit` | `lazygit` | — | No-op | `lazygit` available |
| `vim` | `vim` | — | No-op | `vim` available |
| `yazi` | `yazi` | — | No-op | `yazi` available |
| `ccswitch` | — | tap `farion1231/ccswitch`, cask `cc-switch` | No-op | app or command |
| `mole` | `mole` | — | No-op | `mole` available |
| `gh` | `gh` | — | No-op | `gh` available |
| `opencode` | `opencode` | tap `anomalyco/tap` | No-op | `opencode` available |
| `codex` | — | cask `codex` | No-op | `codex` available |
| `claude-code` | — | cask `claude-code` | No-op | `claude` available |
| `pi` | `pi-coding-agent` | — | No-op | `pi` available |
| `oh-my-pi` | `omp` | tap `can1357/tap` | No-op | `omp` available |

## Configuration ownership

Repository-owned config (tracked files consumed at runtime):

| Component | Config path | Notes |
| --- | --- | --- |
| `git` | `git/config` (XDG `~/.config/git/config`), `git/ignore` | `config.local` is local-only, gitignored |
| `zsh` | `zsh/zshrc`, `zsh/zshenv` + home loader files | Loader files (`~/.zshenv`, `~/.zshrc`) source repo config |
| `zim` | `zsh/zimrc` (symlinked to `~/.zimrc`) | Plugin downloads are local-only |
| `fzf` | `zsh/fzf.zsh` | Consumed via `zsh/zshrc` |
| `starship` | `starship-tmux.toml` | Consumed by `zsh/prompt.zsh`, only active when in `TMUX` and `zsh` configured |
| `tmux` | `tmux/tmux.conf`, `tmux/scripts/` | XDG path `~/.config/tmux/tmux.conf`; TPM plugins downloaded to `~/.tmux/plugins/` |

Package-only components — no repository-managed configuration:

- `lazygit`, `vim`, `yazi`, `mole`, `gh`: formula + availability verification only. Auth, accounts, extensions, preferences, and state remain user-managed.
- `opencode`, `codex`, `claude-code`, `pi`, `oh-my-pi`: AI coding agent CLIs, package + availability only. The `opencode` component uses the `anomalyco/tap` tap for up-to-date releases; `oh-my-pi` uses the `can1357/tap` tap and installs the `omp` command. Auth, accounts, preferences, and runtime state remain user-managed; their config directories (`opencode/`, `codex/`, `claude/`, `pi/`, `omp/`) are gitignored.
- `ccswitch`: tap + cask + availability only. Does not manage CCSwitch preferences, accounts, providers, or application state.

## Windows bootstrap components

`windows-bootstrap/` is manifest-driven and separate from the 17 macOS components above. Package groups live in `windows-bootstrap/packages/`:

| Group | File | Contents |
| --- | --- | --- |
| Base | `base.json` | Git, lazygit, PowerShell 7, Windows Terminal |
| Core | `core.json` | WSL 2 + Ubuntu LTS, JetBrains Mono Nerd Font, RIME profiles (ice, mint, moqi), Mint input-method default, PowerShell profiles |
| Fonts | `fonts.json` | Pinned JetBrains Mono Nerd Font (URL, SHA-256, file pattern) |
| Optional | `optional.json` | 28 WinGet/Microsoft Store items (including Node.js LTS, GitHub CLI, InputTip, Python 3.14, normal-user Spotify, Firefox, Edge, Chrome, 7-Zip, Notepad4, SumatraPDF, Quicker, and PixPin), pinned-download dwall, a SHA-256-pinned interactive PortableApps handoff for PotPlayer, and a signature-verified AppInstaller install for Dia Browser |

Every WinGet item must declare an explicit package ID and silent arguments. Spotify is a normal-user `--scope user` phase because its installer rejects elevation; source token must be non-admin, session ≥1, and Medium integrity. The elevated child imports only a protected owner/SYSTEM-DACL handoff matching SID, run ID, profile, full-manifest SHA-256, and item results, then performs live WinGet verification. PotPlayer uses a fixed PortableApps artifact only as a user-confirmed GUI handoff, never as simulated GUI automation. Per-item reference: [Windows bootstrap packages](windows-bootstrap-packages.md).

## Notes

- `starship` config activates only when the `zsh` component is configured (`zsh/prompt.zsh` sets `STARSHIP_CONFIG`).
- Legacy loaders (`~/.gitconfig`, `~/.tmux.conf`) are removed only when they exactly match old installer-generated content; unknown files are preserved with a warning.
- Removed components are neither installed nor configured. Existing packages and applications are never uninstalled automatically.
