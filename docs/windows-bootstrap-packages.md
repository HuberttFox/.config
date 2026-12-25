# Windows Bootstrap Packages

**English** | [简体中文](windows-bootstrap-packages.zh-CN.md)

Per-item reference for the manifests consumed by [`windows-bootstrap/install.ps1`](../windows-bootstrap/install.ps1). The JSON files under [`windows-bootstrap/packages/`](../windows-bootstrap/packages/) are the source of truth; this page explains what each item installs and how it is verified.

Run order and group selection: `Base` → `Core` → `Optional`. `-Profile Base|Core|Optional|All` selects the subset; `-NoOptional` removes the optional group from `All`.

External `format: 2` manifests are not built-in package manifests and cannot be
mixed into these groups. They use `-Profile Extension`, an explicit plan hash
approval, repository-owned providers, and a protected UAC/Resume snapshot. See
[Windows Bootstrap Extensions](windows-bootstrap-extensions.md).

## Execution model

Every manifest item must define the full contract below, or the installer throws before running anything:

| Field | Purpose |
| --- | --- |
| `name` | Component name used in state and report |
| `mode` | `winget`, `download`, `portable-handoff`, `appinstaller`, `wsl`, `font`, `rime`, `input-method`, `powershell-profile`, or `manual` |
| `version` | Version policy (`winget-latest-stable`, a pinned release, or `manual-review`) |
| `architecture` | `x64` or `all` |
| `silentInstallArgs` | Array of non-interactive arguments |
| `uninstallCommand` | `{ type, args }`; `{wingetId}` is replaced when the uninstall runs |
| `source` | Where the package comes from |
| `checksum` | Integrity/verification policy |
| `verification` | `{ type, ... }` verification metadata |
| `wingetId` | Required when `mode: winget`; retained as reference metadata for a controlled portable handoff |
| `wingetSource` | Optional WinGet source override: `winget` (default) or `msstore` |
| `url` | Required for `mode: download` and `mode: portable-handoff`; exact HTTPS artifact URL |
| `installerType` | Metadata only (`nsis`, `inno`, ...); the silent switches live in `silentInstallArgs` |
| `installLocation` | Preferred absolute install directory (e.g. `D:\Program Files\Git`); used with WinGet `--location` when the drive policy prefers D: |
| `locationSupport` | `inno`, `msi`, `nsis`, `exe`, `portable`, or `none`; `none` disables `--location` for the item |
| `locationProbe` | Relative file checked under the attempted and fallback directories to report the actual location |
| `installVolume` | AppInstaller package volume store path (`Drive:\WindowsApps`); used with `Add-AppxPackage -Volume` when the D: preference is active |
| `cleanupMode` | `winget-uninstall-if-new`, `owned-files-only`, `backup-restore`, or `manual` |
| `executionContext` | `elevated` (default) or `user`; user-scoped items run before UAC and are imported through a SID/run-ID-bound handoff |
| `portableDirectory` | Required for `portable-handoff`; safe relative directory under `-PortableAppsRoot` |
| `reason` | Required for `manual` items; portable-handoff reasons describe the non-automated GUI boundary |

Mode behavior:

- `winget` — `winget list --id <id> --exact` first. Already installed → `completed`, package left untouched. Otherwise `winget install --id <id> --exact --source <winget|msstore> <silentInstallArgs>`, then re-check with `winget list`. The source defaults to `winget`; `wingetSource: msstore` (or a `source: msstore:<productId>` prefix) selects the Microsoft Store source, used for Raycast. Existing packages are never uninstalled or upgraded.
- Failure cleanup — when an install fails after the package became registered, `cleanupMode: winget-uninstall-if-new` removes it immediately; the component result is `failed_cleaned` if removal succeeded, otherwise `failed_uncleaned`.
- Timeout — WinGet installs and uninstalls run under bounded timeouts (900 s install, 300 s uninstall). A stalled process tree is killed and recorded as a failure instead of blocking the run.
- `download` — pinned direct download. The installer runs with `silentInstallArgs` under a 900 s timeout, then the component polls the uninstall registry for up to 60 s. When the item declares `installLocation` with `locationSupport: nsis`, the installer appends `/D=<path>` as the final NSIS argument; the argument assembler keeps `/D=` unquoted even when the Program Files path contains spaces. On failure, `cleanupMode: download-uninstall-if-new` runs the registered uninstaller; an incomplete attempt is kept in the failed list so `-CleanupFailed` can retry.
- `portable-handoff` — normal-user phase downloads the pinned HTTPS PortableApps artifact, checks SHA-256, and records `manual_required`. It never invokes an unverified silent switch. `-LaunchPortableHandoff -PortableAppsRoot <root>` explicitly opens the verified interactive installer; after the user finishes it, `-ConfirmPortableHandoff -PortableAppsRoot <root>` requires the expected launcher and core executable before a `completed` result is possible. Download cache is under the current user's `%LOCALAPPDATA%\WindowsBootstrap\UserPhase\<runId>` and cleanup never removes the selected PortableApps destination.
- `appinstaller` — rolling AppInstaller/MSIX feeds where no stable hash exists. Requires `uri`, `packageName` and `publisher`; `silentInstallArgs` must be empty. The feed is parsed, the package identity/architecture/publisher are asserted, the MSIX signature must be `Valid` from the pinned publisher, dependencies are installed first, and `Get-AppxPackage` confirms the result. An optional `installVolume` selects an Appx package volume when the D: drive policy is active. See [the Dia section](#appinstaller-item--dia-browser).
- `manual` — nothing is installed or downloaded. The item is recorded as `manual_required` with its `reason`, and the run continues.
- Normal-user phase — a non-elevated `Run`/`Resume` first runs only manifest items with `executionContext: user`, then starts the administrator child. The source phase must be non-admin, session ≥1, and Medium Mandatory Level; the handoff root and file must have protected owner-and-SYSTEM-only DACLs. The child requires the current SID, run ID, profile, fresh timestamp, exact result set, and a canonical SHA-256 fingerprint of every selected manifest item, then live-verifies Spotify with `winget list` before recording success. Starting already elevated cannot downgrade its token, so user-context items remain `manual_required` rather than being run incorrectly.
- Non-WinGet modes are executed by dedicated bootstrap functions (WSL, font, RIME bridge, input method, managed profiles).

Post-run `final-verification` checks `git.exe`, `pwsh.exe`, `wt.exe`, a live WSL 2 Ubuntu, the managed PowerShell profile block, and live completion for the Font, RIME (ice, mint and moqi), input-method, and profile components.

## Selection and uninstall

Optional packages can be selected instead of installing the whole group. Every mode is mutually exclusive; passing none of them keeps the original behavior of installing the entire optional group.

| Mode | Flag | Effect |
| --- | --- | --- |
| Nothing | *(no flag)* | Installs every optional item in the selected profile |
| Explicit | `-OptionalItem 'GitHub.cli','Python.Python.3.14'` | Installs only the named items; accepts `name` or Windows package ID, case-insensitive, and comma-separated strings |
| All | `-SelectAllOptional` | Installs every optional item, identical to the default |
| None | `-NoOptionalSelection` | Installs no optional item; base and core still run |
| Menu | `-InteractiveOptional` | Prints a numbered list and reads a selection |

Keyword tokens `all` and `none` are also accepted inside `-OptionalItem`. Unknown or ambiguous entries throw before anything is installed. The selection is part of the package-plan hash, so `-PlanOnly` shows exactly what a run would touch.

Uninstall is a separate operation: `-UninstallOptional` with the same selection flags removes only the selected optional items. It never installs, never touches base/core components, and never deletes application data. Machine-scoped packages run under UAC; user-scoped packages must be removed from a normal-user terminal, so an elevated invocation reports them as `manual_required` instead of failing. Providers without an automated uninstall contract (`download`, `portable-handoff`, `manual`) are reported as `manual_required` rather than guessed at.

```powershell
# Install only two optional packages
.\windows-bootstrap\install.ps1 -Profile All -OptionalItem 'Node.js LTS','GitHub CLI'

# Show the resulting plan without touching the machine
.\windows-bootstrap\install.ps1 -Profile All -OptionalItem 'Node.js LTS' -PlanOnly

# Remove one optional package
.\windows-bootstrap\install.ps1 -Profile Optional -UninstallOptional -OptionalItem 'InputTip'
```

## Base group — `base.json`

| Item | WinGet ID | Silent arguments | Verified by | Cleanup |
| --- | --- | --- | --- | --- |
| Git | `Git.Git` | `--silent --accept-source-agreements --accept-package-agreements --disable-interactivity` | `winget list`; final check runs `git.exe --version` | uninstall-if-new |
| PowerShell 7 | `Microsoft.PowerShell` | same | `winget list`; final check requires `pwsh.exe` with major version ≥ 7 | uninstall-if-new |
| Windows Terminal | `Microsoft.WindowsTerminal` | same | `winget list`; final check runs `wt.exe --version` | uninstall-if-new |
| lazygit | `JesseDuffield.lazygit` | same | `winget list` | uninstall-if-new |

## Core group — `core.json`

| Item | Mode | Source / action | Verification | Cleanup |
| --- | --- | --- | --- | --- |
| WSL 2 + Ubuntu LTS | `wsl` | `wsl --install --distribution Ubuntu-24.04 --no-launch`, then default version 2 | `wsl --list --verbose`: Ubuntu distribution present with version 2 | manual — Windows servicing; if a reboot is required the bootstrap registers a one-time logon resume task and continues with `-Resume`. Disabled firmware virtualization or a missing `VirtualMachinePlatform` feature is reported as `manual_required` with the exact reason instead of a generic install failure. |
| JetBrains Mono Nerd Font | `font` | pinned `v3.5.1` release archive, `sha256:fab782a66f7d3019da64f6572db9fc5d3a4bcb19f9fa13e2d8a62e3693d6396e` | selected TTF files exist under `%LOCALAPPDATA%\Microsoft\Windows\Fonts` and each is registered in `HKCU\...\Fonts` **with its absolute path** | owned-files-only |
| Mint RIME | `rime` | runs `windows/install.ps1 -InitialProfile mint -DeployMode Quiet -NoRaycast` | a fresh `install-report.json` written during this invocation (time window + SHA-256), `completed` results for **ice, mint and moqi**, and the matching root/Junction | manual |
| Mint input method default | `input-method` | current-user language list | Weasel TIP present (GUID `{A3F4CDED-…}` or flat `0804:E02…0804` form), English entry preserved, default input-method override set to that TIP | manual |
| PowerShell profiles | `powershell-profile` | [`windows-bootstrap/config/powershell/profile.ps1`](../windows-bootstrap/config/powershell/profile.ps1) managed block | exact managed block present in both Windows PowerShell 5.1 and PowerShell 7 profile files | backup-restore |

The `powershell-profile` component also performs two host fixes that the profile block needs in order to work at all:

- **Execution policy** — Windows PowerShell 5.1 defaults to `Restricted`, so the managed profile cannot load and every 5.1 session reports `running scripts is disabled`. The installer sets `RemoteSigned` in the `CurrentUser` scope for both shells (`HKCU\Software\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell` and `..._7`) and records the previous value. It never writes `LocalMachine` and never touches `MachinePolicy`/`UserPolicy`, which belong to an administrator or domain GPO.
- **Windows Terminal appearance** — installs the `Catppuccin Mocha` scheme (background `#1E1E2E`), selects it in `profiles.defaults`, and applies the reference font block (size 10, `extra-black`, cellHeight `1.2`) plus cursor, opacity, acrylic and padding. The font face is probed from the installed families (`JetBrainsMono NFM`, `JetBrainsMono Nerd Font Mono`, …) instead of hard-coded, because the pinned Nerd Fonts archive registers abbreviated family names and a mismatched name makes Windows Terminal report "unable to find the following fonts". The settings file is parsed and re-emitted rather than string-patched, so unknown keys, profiles and keybindings survive; if the file is not plain JSON (contains comments) the step reports `manual_required` instead of rewriting it.
- **Windows Terminal default profile** — points `defaultProfile` at the PowerShell 7 profile.

The profile block itself is written to be version-tolerant: `-PredictionSource` is feature-detected because Windows PowerShell 5.1 ships a PSReadLine without it (and that parameter-binding error cannot be suppressed with `-ErrorAction`), and the cosmetic PSReadLine calls sit inside `try`/`catch` so a host without virtual terminal support still loads the profile.

WSL detection deliberately trusts `Win32_ComputerSystem.HypervisorPresent`: once Hyper-V or Virtualization Based Security owns the CPU, `Win32_Processor.VirtualizationFirmwareEnabled` reports `False` even though virtualization works, so reading that flag alone would refuse WSL on a healthy host. When the DISM PowerShell module is unavailable (it fails with `Class not registered` on some machines), the `VirtualMachinePlatform` state is read from `dism.exe /online /get-features /format:table` instead.

The RIME component installs **ice, mint and moqi**. The provider deliberately omits `-Profiles`: `pwsh -File` binds only the first token of a multi-value parameter, while a comma-joined `ice,mint,moqi` is rejected by the installer's `ValidateSet`, so it relies on the `windows/install.ps1` default (all three) and still activates mint initially. Completion requires all three profiles to report `completed`; a missing scheme is an incomplete run.

## Optional group — `optional.json`

WinGet items — same silent arguments, verify via `winget list`, cleanup `winget-uninstall-if-new`:

| Item | WinGet ID |
| --- | --- |
| Obsidian | `Obsidian.Obsidian` |
| Typora | `appmakes.Typora` |
| Thunderbird | `Mozilla.Thunderbird` — `D:\Program Files\Mozilla Thunderbird` |
| Telegram | `Telegram.TelegramDesktop` |
| Steam | `Valve.Steam` |
| CC-Switch | `farion1231.CC-Switch` |
| Clash Verge Rev | `ClashVergeRev.ClashVergeRev` |
| Zen Browser | `Zen-Team.Zen-Browser` — `D:\Program Files\Zen Browser` |
| Raycast | `9PFXXSHC64H3` (Microsoft Store source) |
| Baidu Netdisk | `Baidu.BaiduNetdisk` |
| Quark Netdisk | `Alibaba.QuarkCloudDrive` |
| Eudic | `EuSoft.Eudic` |
| Visual Studio Code | `Microsoft.VisualStudioCode` |
| PyCharm Community Edition | `JetBrains.PyCharm.Community` |
| Firefox | `Mozilla.Firefox` |
| Microsoft Edge | `Microsoft.Edge` |
| Google Chrome | `Google.Chrome` |
| Python 3.14 | `Python.Python.3.14` |
| Node.js LTS | `OpenJS.NodeJS.LTS` |
| GitHub CLI | `GitHub.cli` — `D:\Program Files\GitHub CLI` |
| 7-Zip | `7zip.7zip` |
| Notepad4 | `zufuliu.notepad4` ([GitHub](https://github.com/zufuliu/notepad4)) |
| SumatraPDF | `SumatraPDF.SumatraPDF` ([GitHub](https://github.com/sumatrapdfreader/sumatrapdf)) |
| Quicker | `LiErHeXun.Quicker` |
| PixPin | `PixPin.PixPin` |
| Geek Uninstaller | `GeekUninstaller.GeekUninstaller` |
| Spotify | `Spotify.Spotify` — normal-user phase only, `--scope user` |
| InputTip | `abgox.InputTip` — normal-user phase only, `--scope user`, portable EXE |
| Codex CLI | `OpenAI.Codex` — machine scope, portable ZIP, `D:\Program Files\Codex CLI` |
| Claude Code | `Anthropic.ClaudeCode` — machine scope, portable EXE, `D:\Program Files\Claude Code` |
| OpenCode CLI | `Anomaly.OpenCode` — machine scope, portable ZIP, `D:\Program Files\OpenCode CLI` |
| Pi CLI | `EarendilWorks.pi` — machine scope, portable ZIP, `D:\Program Files\Pi CLI` |
| oh-my-pi | `can1357.oh-my-pi` — machine scope, portable EXE, `D:\Program Files\oh-my-pi` |

### AppInstaller item — `Dia Browser`

The Browser Company publishes only a rolling AppInstaller for Windows: [`Dia.x64.appinstaller`](https://releases.diabrowser.com/windows/release/Dia.x64.appinstaller) currently resolves to version 1.9.0.292, and the versioned MSIX URL changes with every release. There is no WinGet package and no versioned installer with a stable SHA-256, so the item uses `mode: appinstaller` instead of a pinned download.

The trust model is **pinned publisher, floating version**:

1. Fetch the feed over HTTPS and require the appinstaller's host to match the item's `uri`.
2. Assert the feed's `MainPackage` identity: exact `Name`, the declared `ProcessorArchitecture`, and a `Publisher` DN that contains the pinned `CN=` organization (substring match, because certificate authorities reorder RDN segments).
3. Require the resolved MSIX URL to be same-origin with the feed and to carry a rooted semantic version.
4. Download the MSIX, require `Get-AuthenticodeSignature` to report `Valid`, and require the signer subject to contain the pinned `CN=`.
5. Install declared dependencies first, then the main package with `-DependencyPath` and `-ForceApplicationShutdown`, and confirm with `Get-AppxPackage`. If `installVolume` is declared, the installer resolves `Get-AppxVolume` or calls `Add-AppxVolume` for `Drive:\WindowsApps` and passes the returned volume to `Add-AppxPackage -Volume`.

Framework dependencies are signed by their own vendor (for example `Microsoft.VCLibs.140.00.UWPDesktop` by Microsoft), so they are checked for a valid signature only — never against the app's pinned publisher.

The reported details record the resolved version, the MSIX SHA-256, the signature status and the signer, so a floating install is auditable after the fact even though the hash is not an admission criterion. Rejection at any step is `failed_uncleaned` and nothing is installed. An existing package short-circuits to `completed` / `Already installed`, so the bootstrap never upgrades or moves behind the user; the report includes its current install location. If deployment fails with `0x80073D02` (apps holding the shared framework), the result is `manual_required` with the list of apps to close. Uninstall stays out of scope (`cleanupMode: manual`).

Dia Browser declares `installVolume: D:\WindowsApps`. When `D:` passes the drive policy, the bootstrap registers or reuses that package volume and installs the MSIX there. If `D:` is not eligible, the default Windows package volume is used; the report records `attemptedLocation` only when a D: volume was requested and always records `actualLocation` from `Get-AppxPackage`. Existing packages are not moved to D:. Appx package volumes must use the `Drive:\WindowsApps` layout, so a per-user MSIX package cannot be placed under `D:\Program Files`.

InputTip is a single-file portable AutoHotkey program that indicates the active input-method state through the mouse cursor. Its manifest entry carries an `inputTipConfig` block, so installing it also enables the two settings that make it useful:

| Setting | Written value | Effect |
| --- | --- | --- |
| `cursorActive` | `1` | Replaces system cursors with per-state colored sets |
| `launchAtStartup` | `2` | Start with Windows through a Startup-folder shortcut |

The bootstrap stops any running `InputTip.exe`, rewrites only those two keys in `data/config.ini` (unrelated settings in the file are preserved), creates `abgox.InputTip.lnk` in the user Startup folder pointing at the portable exe, then restarts the process and confirms it stays running. Configuration is applied both on a fresh install and on a rerun where the package is already present, so an existing installation is never left silently disabled.

InputTip unpacks `InputTip.updater.exe` into `%TEMP%` on every start using `FileInstall`'s overwrite flag. A copy left behind by an interrupted start makes that call fail with `Error: Failed … FileInstall("InputTip.updater.exe", A_Temp "/abgox.InputTip.updater.exe", 1)` and the process exits before any cursor work happens — which looks like "InputTip did not start with Windows" even though the startup entry is correct. The bootstrap therefore removes the stale copy before launching and samples process survival over a short window instead of checking once, because that failure exits within the first second.

Cursor styles are applied through the Win32 `SetSystemCursor` API rather than the `HKCU\Control Panel\Cursors` registry values, so the registry keys keep showing the Windows defaults even while the feature is active. Verify by checking the live cursor handle, not the registry.

### Unsigned executables and Smart App Control

`InputTip.exe` is not digitally signed. On a host with Smart App Control enabled
(`HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy` →
`VerifiedAndReputablePolicyState = 1`), Windows blocks it at launch with
`An Application Control policy has blocked this file`, and the same applies to
other unsigned launchers such as Python's `pip.exe`. This is a host security
setting, not an installation failure: `winget` still reports the package as
installed, and the bootstrap reports the item as installed because it verifies
WinGet registration only.

The block is reputation-based and independent of location — copying the same
binary to `%TEMP%` or `C:\ProgramData` does not help. Signed binaries
(`python.exe`, `node.exe`, `gh.exe`) and long-established unsigned ones such as
Weasel's launchers still run.

The bootstrap inspects the registry value on every `Run`/`Resume` and records a
`smart-app-control` result during preflight. It never changes the setting on its
own. To turn it off, pass the explicit opt-in:

```powershell
.\windows-bootstrap\install.ps1 -Profile All -DisableSmartAppControl
```

With the switch, the installer writes `VerifiedAndReputablePolicyState = 0`, runs
`CiTool.exe -r` to refresh the active policy, re-reads the value, and records the
previous value plus the CiTool exit code in the report. Without the switch, an
enforced state is reported as `manual_required` so the block is never silently
mistaken for a broken installation.

Treat this as a deliberate security trade-off: Smart App Control is a host
security boundary, and on older Windows builds turning it back on required a
reset. Decide per machine rather than defaulting it on everywhere.

Consequence for the optional group: a package whose launcher is unsigned may
install successfully and still not start while the policy is enforced.

## Normal-user special items

| Item | Mode / source | Default result | Completion boundary |
| --- | --- | --- | --- |
| Spotify | `winget:Spotify.Spotify`, `--scope user` | `completed` only after normal-user install and elevated `winget list` recheck | Must begin from a normal, medium-integrity desktop terminal. The WinGet installer rejects an administrator token. |
| PotPlayer | `portable-handoff`, PortableApps.com `PotPlayerPortable_1.7.22980.paf.exe` | `manual_required` after download + SHA-256 check | No silent extraction is claimed. User explicitly launches the verified GUI installer, chooses a destination below `-PortableAppsRoot`, then explicitly confirms a launcher/core-EXE layout check. |

PotPlayer's official `Daum.PotPlayer` WinGet/NSIS route remains excluded from automation: guest testing stalled with `/S` and override arguments. The PortableApps.com page states that its package is made with publisher permission and publishes SHA-256 `9c6b0364be94af7bbd117dd05df7485dfd965ee8785e44af6a0129c745f21913`; the bootstrap pins both the direct HTTPS URL and that hash. This is a controlled interactive handoff, not a claim of first-party portable distribution or unattended installation.

Commands for the explicit PotPlayer handoff (run from a normal, non-elevated desktop terminal):

```powershell
# Download and verify only; installer is not launched.
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps'

# Explicitly open verified GUI installer. Choose D:\PortableApps\PotPlayerPortable in its UI.
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -LaunchPortableHandoff

# After the installer exits, verify launcher/core files and record completion.
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -ConfirmPortableHandoff
```

## Pinned download item — `dwall`

| Item | Version | URL | SHA-256 | Silent args | Verification | Cleanup |
| --- | --- | --- | --- | --- | --- | --- |
| dwall | 0.2.5 | `https://github.com/dwall-rs/dwall/releases/download/v0.2.5/Dwall.Settings_0.2.5_x64-setup.exe` | `sha256:c448c0d28843523f6121d9edff7d03dd74f422b83f97d0de42b3087f3a182fee` | `/S` | uninstall-registry entry `Dwall Settings`; `D:\Program Files\dwall` (`Dwall Settings.exe`) | download-uninstall-if-new |

`dwall` declares `installLocation: D:\Program Files\dwall`, `locationSupport: nsis`, and `locationProbe: Dwall Settings.exe`. Its NSIS installer is Tauri's default `CurrentUser` mode, which honors `/D=` in silent installs; the raw `/D=` argument path keeps the Program Files location unquoted as NSIS requires. On a host where D: is not eligible, the same relative path is used on the system drive (`C:\Program Files\dwall`).

## Install location policy

When `D:` is a local fixed disk (`DriveType 3`) with at least 10 GB free, items target D: through their provider's mechanism: WinGet `--location` for WinGet items, NSIS `/D=<path>` for download items with `locationSupport: nsis`, and an Appx package volume at `Drive:\WindowsApps` for AppInstaller items with `installVolume`. Otherwise file-path items use the same relative path on the system drive and AppInstaller items use the default package volume. Installers that ignore the request still install normally, and the run records `attemptedLocation` plus, when `locationProbe` matches, `actualLocation` — the report never claims a move that did not happen. Git, Visual Studio Code, PyCharm Community Edition, Firefox, 7-Zip, Notepad4, SumatraPDF, Quicker, PixPin, Thunderbird, Zen Browser, GitHub CLI, Codex CLI, Claude Code, OpenCode CLI, Pi CLI, and oh-my-pi are verified pilots for this behavior. `dwall` and Dia Browser now carry D: targeting contracts; native-guest verification of those two is still pending.

Machine scope remains necessary for the Git, Visual Studio Code, and PyCharm installers; the other location-preference entries use their source-specific, guest-tested scope contracts. Guest verification resolved the listed pilots under `D:\Program Files\...`. Chrome ignored the requested location and Python's Burn installer rewrote it during probing, so neither declares `installLocation`; Edge remains at its Windows-managed default location.

Python 3.14, Node.js LTS, and GitHub CLI are installed machine-wide. The WinGet Python manifest passes `InstallAllUsers=1 PrependPath=1` to the Burn installer, and the Node.js and GitHub CLI MSIs register their command directories on the machine `PATH`. The bootstrap verifies WinGet registration; open a new terminal after the run so the updated machine environment is inherited. Codex CLI, Claude Code, OpenCode CLI, Pi CLI, and oh-my-pi use WinGet portable ZIP/EXE packages at machine scope, so their command shims are registered on the machine `PATH` the same way.

## Changing the manifests

- Add every required contract field; `windows-bootstrap/tests/run.ps1` includes manifest-contract regression coverage (missing fields, unsupported architecture, missing WinGet ID).
- Promote a `manual` item to `winget` after its package ID, silent install, verification, and silent uninstall are all pinned and tested; use `wingetSource: msstore` for Microsoft Store-only products. User-scope packages must declare `executionContext: user` and `--scope user`; do not try to reverse UAC from an elevated process.
- Direct-download items require an HTTPS `url`, a `sha256:` checksum, a `registry-uninstall` uninstall contract, and an `uninstall-registry` verification display name; the suite covers the contract and command-line parsing. A download `installLocation` requires an NSIS installer, `locationSupport: nsis`, and `locationProbe`.
- An `appinstaller` item may declare `installVolume`; it must be a `Drive:\WindowsApps` package-volume path.
- A `portable-handoff` requires HTTPS, pinned SHA-256, `executionContext: user`, `uninstallCommand.type: manual`, a safe relative `portableDirectory`, and safe relative launcher/core-executable layout paths. It must not gain silent arguments unless a repeatable unattended installer contract is independently accepted.
- Pinned release sources (like the font archive) must carry an exact URL and SHA-256; WinGet items rely on the WinGet source and signature checks.
