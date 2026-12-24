# Documentation

**English** | [简体中文](README.zh-CN.md)

Technical documentation for the dotfiles bootstrap repository.

## Index

| Doc | Contents |
| --- | --- |
| [Architecture](architecture.md) | Installer pipeline, component model, transaction system, Zsh policy, scope and ignored paths |
| [Components](components.md) | Per-component reference: formulae, taps, casks, apply/verify behavior |
| [Development](development.md) | Setup, validation, Bash style, component authoring checklist |
| [Troubleshooting](troubleshooting.md) | Common failures, error messages, and fixes |
| [Secrets](secrets.md) | `.env` contract, renderer behavior, security rules |
| [Windows bootstrap](../windows-bootstrap/README.md) | Unattended Windows 11 entry, lifecycle state machine, recovery, manifests |
| [Windows bootstrap packages](windows-bootstrap-packages.md) | Per-item reference for built-in `windows-bootstrap/packages/*.json`: WinGet IDs, silent args, verification, manual-required reasons |
| [Windows bootstrap extensions](windows-bootstrap-extensions.md) | Restricted `format: 2` external software manifests: provider boundary, schema, plan approval, protected snapshot, and templates |
| [Windows RIME](../windows/README.md) | Separate Windows 11/PowerShell 7 x64 RIME profiles, recovery/report semantics, and native acceptance boundary |
| [Windows acceptance evidence](handoff-windows-rime-native-acceptance-evidence.md) | Disposable-guest PASS/BLOCKED/UNVERIFIED record for bootstrap and RIME |
| [Linux and WSL](linux.md) | Server-only Ubuntu LTS/Debian and WSL2 installer: components, pinned downloads, login-shell policy, validation |

## Quick reference

- macOS installer: `./install.sh` (see [README](../README.md))
- Windows bootstrap: `pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1` on Windows 11 x64 (Windows PowerShell 5.1 or PowerShell 7); `-DryRun` is mutation-free. Root dispatchers: `bootstrap.sh` (macOS/Linux/WSL shells and Windows Git Bash/MSYS2/Cygwin), `bootstrap.cmd` (Windows cmd/Explorer/PowerShell), and `bootstrap.ps1` (PowerShell 5.1/7 and pwsh on macOS/Linux) route to the matching installer. If scripts are disabled, use `bootstrap.cmd`, `windows-bootstrap\install.cmd`, `-ExecutionPolicy Bypass`, or `Set-ExecutionPolicy -Scope Process Bypass`.
- Windows bootstrap packages: [windows-bootstrap-packages.md](windows-bootstrap-packages.md) — every built-in item's WinGet ID, silent arguments, verification, and cleanup policy.
- Windows bootstrap extensions: [windows-bootstrap-extensions.md](windows-bootstrap-extensions.md) — restricted external manifests, plan approval, and UAC/Resume provenance.
- Windows RIME: direct entrypoint `pwsh.exe -NoProfile -File .\windows\install.ps1` on Windows 11 x64; the unified bootstrap runs it for the RIME step (ice, mint and moqi).
- Agent guidelines: [AGENTS.md](../AGENTS.md)
- Linux/WSL installer: `./linux/install.sh` (see [linux.md](linux.md)) — server-only Ubuntu LTS/Debian and WSL2 Ubuntu; `--only`, `--skip`, `--no-shell-switch`, `--rollback`.
- macOS sandbox tests: `./tests/integration.sh`
- Linux sandbox tests: `./tests/linux.sh`; WSL2 acceptance evidence is recorded in [linux.md](linux.md), bare-metal Ubuntu/Debian remains uncertified.
- Windows portable tests: `pwsh -NoProfile -File .\tests\windows\run.ps1`; they are not Windows-native acceptance.
