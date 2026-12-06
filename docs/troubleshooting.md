# Troubleshooting

**English** | [简体中文](troubleshooting.zh-CN.md)

Common failures, error messages, and fixes.

## Installer rejects non-macOS / root

```
This installer supports macOS only.
This installer must be run as a non-root user.
```

Run on macOS as a regular user. The installer never supports Linux or package managers other than Homebrew.

## Zsh gate stops the run

```
安装器仅允许 macos 系统的终端 zsh shell 情况下运行。
```

`/bin/zsh` is required whenever `zsh` or `zim` is selected and the current shell is not Zsh. Fixes:

- Run from Zsh, or
- Pass `--configure-zsh` to configure without switching, or
- Pass `--switch-shell` to configure and then `chsh -s /bin/zsh` (requires the `zsh` component).

`--no-shell-switch` skips Zsh/Zim entirely on non-Zsh runs.

## Shell switch did not change login shell

```bash
$ zsh    # new terminal or: exec /bin/zsh -l
```

The installer never edits `/etc/shells` and never replaces the current shell process. If `chsh` failed, run it manually:

```bash
chsh -s /bin/zsh
```

The installer only switches when `/bin/zsh` is already registered in `/etc/shells` and a terminal is interactive.

## Rollback reports a conflict

```
Rollback conflict: /path/to/file
```

A managed path changed after install. Rollback preserves your edits and stops. To restore anyway (backing up the current version under that run's `rollback-conflicts/`):

```bash
./install.sh --rollback-force latest
```

## `--dry-run` fails

`--dry-run` is intentionally unsupported. Use the sandbox integration suite:

```bash
./tests/integration.sh
```

## Renderer fails / missing Raycast keys

```
Missing required Raycast key in .env
Missing .env
```

Copy `.env.example` to `.env`, fill values, `chmod 600 .env`, then rerun `./scripts/render-raycast-providers`. The renderer validates values, writes atomically with mode `0600`, and never prints secrets.

## Component skipped unexpectedly

Log shows `Zsh configuration skipped` — the run is non-interactive or `--no-shell-switch` suppressed the prompt. Use `--configure-zsh` or `--switch-shell` for deterministic Zsh configuration.

## Legacy loader preserved with a warning

```
Preserving user-managed file: ~/.gitconfig
```

Files not matching old installer-generated content are left untouched. Inspect and merge manually; the installer does not overwrite unknown user files.

## Windows bootstrap refuses a new run

```
Previous Windows bootstrap run is unfinished (failed); use -Resume or inspect -Report before starting a new run
```

The previous run did not finish. Inspect `-Report`, fix the reported component, then run `-Resume` or `-CleanupFailed`. A completed state also rejects a new `Run`; use `-Verify` or `-Report` instead.

## Windows reports missing fonts

`Unable to find the following fonts` has two independent causes:

- **Windows Terminal** — `profiles.defaults.font.face` names a family that is not installed. The pinned Nerd Fonts archive registers abbreviated families (`JetBrainsMono NFM`, `JetBrainsMono NF`, …), which need not match the long `JetBrainsMono Nerd Font Mono` name used by other builds. The bootstrap probes the installed families and writes one that exists; rerun it, or set the face manually to a family listed in Windows Terminal settings.
- **Weasel/RIME** — Mint's upstream `weasel.yaml` lists the macOS-only `SF Pro` and the uninstalled `Noto Color Emoji` in `style/font_face`. The managed `weasel.custom.yaml` overrides that list with Windows-available fonts. Redeploy with `windows/install.ps1` to apply it.

Per-user fonts must be registered under `HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts` **with the absolute file path**. A bare filename — what earlier installer builds wrote — leaves the font unloadable even though the file and the registry value both exist. Rerunning the bootstrap repairs those entries and registers the fonts in the current session, so no logoff is required.

## Mint input method reports "Chinese language is not present"

`Get-WinUserLanguageList` can merge languages into one entry whose `LanguageTag` is a joined string such as `en-US zh-Hans-CN`. Matching that string with `^zh` fails, so earlier builds reported a missing Chinese language on a correctly configured host. Fixed snapshots split the tag list and match each tag individually.

The Weasel tip is also accepted in both registration shapes: the GUID-keyed form `0804:{A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A}{…}` written by Weasel 0.17.4, and the flat `0804:E02…0804` form. A run now sets `Get-WinDefaultInputMethodOverride` to the detected tip; verify with that cmdlet, whose `Description` should read `Chinese (Simplified, Mainland China) - Weasel`.

## AppInstaller item fails to deploy

`Dia Browser` installs through the rolling AppInstaller/MSIX feed. Failures are explicit:

- **`AppInstaller feed rejected`** — the feed was unreachable, the package name/architecture did not match the pinned identity, the publisher DN did not contain the pinned `CN=`, or the MSIX URL was not same-origin over HTTPS. Nothing is installed; check upstream, do not edit the manifest to accept a mismatch.
- **`AppInstaller package rejected`** — the MSIX signature is not `Valid` or the signer is not the pinned publisher. Nothing is installed.
- **`Add-AppxPackage failed … 0x80073D02`** — other Store apps hold the shared framework. The result is `manual_required` and lists them; close those apps and rerun. The provider already passes `-ForceApplicationShutdown`, so remaining cases mean a user process that refuses to close.
- **`Already installed`** — expected on a rerun; the bootstrap never upgrades an existing package.

A successful run records the resolved version, MSIX SHA-256, signature status and signer in `report.json`, so a floating install is auditable after the fact.

## Windows bootstrap lock contention

`bootstrap.lock` and `install.lock` paths may remain on disk after a run. Persistence is expected: the lock is exclusive only while a handle is held, and a later run reuses the same path. If acquisition fails, wait for the other bootstrap process to exit and retry; do not delete the lock file to force progress.

## Windows bootstrap failure outcomes

Exit code `1` means at least one component was `failed`, `failed_uncleaned`, or `recovery_required`; later components still ran. `manual_required` is a review step, not a crash (for example a missing input-method TIP or no silent-install protocol). `-CleanupFailed` removes or restores only current-run owned, fingerprint-matching paths; unknown software, AppData, and registry entries are preserved. `-DryRun` creates no state, report, or lock files and is the only mutation-free diagnostic.

## Windows RIME rejects host or PowerShell

```
Windows 11 build 22000 or later is required
64-bit PowerShell 7 is required
Trusted PowerShell host signature is invalid
```

Windows RIME is separate from the macOS installer. Run it only on Windows 11
x64 using a signed PowerShell 7 x64 `pwsh.exe`:

```powershell
pwsh.exe -NoProfile -File .\windows\install.ps1
```

Do not use Windows PowerShell 5.1 or a 32-bit host. Do not repair an
untrusted-host error by putting another `pwsh.exe` earlier in `PATH`: the UAC
ACL fallback intentionally rejects PATH lookup, nonmatching `$PSHOME`,
reparse paths, wrong leaf names, and non-Microsoft signatures.

## Windows RIME reports `recovery_required`

A profile switch failed and Registry rollback either failed or did not read
back exactly as its prior `{ Exists, Value }` snapshot. Preserve
`install-report.json`, `state.json`, `.RimeConfig.<transaction>.previous`, and
current Registry evidence. Do not delete or recreate the selector manually.
Resolve it on Windows, then run a managed recovery/switch after verifying the
owner SID and expected root.

## Windows RIME control or Raycast component failed

`install-report.json` records independent `runtime`, profile, `switch`,
`control`, and `raycast` results. A later `control` or `raycast` failure does
not erase successful profile evidence. Fix the reported source/destination or
user-file conflict, then rerun installation; use `manual_required` to perform
the requested review/copy instead of overwriting user files.

## Windows RIME cache or native behavior differs

Moqi stages are keyed by lock pins, URLs, SHA-256 values, selection patterns,
dependencies, stage format, and Lite/Full variant. An older cache stage may
remain safely unused after a rule change; do not delete unknown cache paths.

Portable tests cannot diagnose native Registry views, UAC, ACL inheritance,
NTFS Junction recovery, Weasel deployment, cross-SID/session process control,
reparse races, or Raycast execution. Follow [Native Windows acceptance](architecture.md#native-windows-acceptance) on a Windows 11 x64 host, and see
[the acceptance evidence](handoff-windows-rime-native-acceptance-evidence.md)
for what has been verified so far. Final path checks reduce but do not
eliminate the residual reparse syscall race.
