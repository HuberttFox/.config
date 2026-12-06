# 故障排查

[English](troubleshooting.md) | **简体中文**

常见失败、报错信息与修复。

## 安装器拒绝非 macOS / root

```
This installer supports macOS only.
This installer must be run as a non-root user.
```

请在 macOS 上以普通用户运行。安装器不支持 Linux，也不使用除 Homebrew 外的包管理器。

## Zsh 闸门中止运行

```
安装器仅允许 macos 系统的终端 zsh shell 情况下运行。
```

当前 Shell 非 Zsh 且选择了 `zsh` 或 `zim` 时，必须存在 `/bin/zsh`。修复：

- 从 Zsh 运行，或
- 传 `--configure-zsh` 只配置不切换，或
- 传 `--switch-shell` 配置后 `chsh -s /bin/zsh`（要求选中 `zsh` 组件）。

非 Zsh 运行时，`--no-shell-switch` 会完全跳过 Zsh/Zim。

## 切换 Shell 后登录 Shell 未变

```bash
$ zsh    # 新开终端，或：exec /bin/zsh -l
```

安装器绝不修改 `/etc/shells`，也绝不替换当前 Shell 进程。若 `chsh` 失败，手动执行：

```bash
chsh -s /bin/zsh
```

安装器仅在 `/bin/zsh` 已注册到 `/etc/shells` 且终端可交互时才切换。

## 回滚报告冲突

```
Rollback conflict: /path/to/file
```

某受管路径在安装后被修改。回滚会保留你的修改并停止。要强行恢复（当前版本备份到该次运行的 `rollback-conflicts/`）：

```bash
./install.sh --rollback-force latest
```

## `--dry-run` 失败

`--dry-run` 故意不支持。请用沙箱集成测试：

```bash
./tests/integration.sh
```

## 渲染器失败 / 缺少 Raycast 密钥

```
Missing required Raycast key in .env
Missing .env
```

复制 `.env.example` 为 `.env`，填入值并 `chmod 600 .env`，然后重跑 `./scripts/render-raycast-providers`。渲染器会校验值、以 `0600` 权限原子写入，且绝不打印密钥。

## 组件意外被跳过

日志显示 `Zsh configuration skipped` — 运行是非交互式的，或 `--no-shell-switch` 禁用了询问。需要确定性的 Zsh 配置时，使用 `--configure-zsh` 或 `--switch-shell`。

## 旧 loader 保留并警告

```
Preserving user-managed file: ~/.gitconfig
```

内容不匹配旧安装器模板的文件不会被改动。请自行检查并手动合并；安装器不覆盖未知的用户文件。

## Windows bootstrap 拒绝新运行

```
Previous Windows bootstrap run is unfinished (failed); use -Resume or inspect -Report before starting a new run
```

上一次运行未完成。先运行 `-Report`，修复报告中指出的组件，然后执行 `-Resume` 或 `-CleanupFailed`。已完成的 state 同样会拒绝新的 `Run`；请改用 `-Verify` 或 `-Report`。

## Windows 提示找不到字体

`Unable to find the following fonts` 有两个独立来源：

- **Windows Terminal** — `profiles.defaults.font.face` 指向了未安装的家族。固定版本的 Nerd Fonts 归档注册的是缩写家族名（`JetBrainsMono NFM`、`JetBrainsMono NF` 等），不一定与其它发行版使用的长名 `JetBrainsMono Nerd Font Mono` 一致。bootstrap 会探测已安装家族并写入实际存在的名字；重跑即可，或在 Windows Terminal 设置里手动选择列表中的家族。
- **Weasel/RIME** — 薄荷上游的 `weasel.yaml` 在 `style/font_face` 中列了 macOS 专属的 `SF Pro` 与未安装的 `Noto Color Emoji`。受管的 `weasel.custom.yaml` 会用 Windows 可用字体覆盖该列表；重新部署 `windows/install.ps1` 即可生效。

用户字体必须在 `HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts` 中以**绝对路径**注册。旧版安装器写入的裸文件名会导致字体无法加载，即使文件和注册表值都存在。重跑 bootstrap 会修复这些条目，并在当前会话中注册字体，无需注销。

## Mint 输入法报 “Chinese language is not present”

`Get-WinUserLanguageList` 可能把多个语言合并成一条，其 `LanguageTag` 是 `en-US zh-Hans-CN` 这样的拼接字符串。用 `^zh` 去匹配该字符串会失败，导致旧版安装器在配置正确的机器上误报缺少中文语言。修复后的快照会先拆分标签列表，再逐个匹配。

Weasel 的 TIP 同时接受两种注册形式：Weasel 0.17.4 写入的 GUID 形式 `0804:{A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A}{…}`，以及扁平的 `0804:E02…0804`。运行会把 `Get-WinDefaultInputMethodOverride` 设为检测到的 TIP；可用该 cmdlet 验证，其 `Description` 应显示 `Chinese (Simplified, Mainland China) - Weasel`。

## AppInstaller 项部署失败

`Dia Browser` 通过滚动的 AppInstaller/MSIX 源安装，失败原因是明确的：

- **`AppInstaller feed rejected`** — feed 不可达、包名/架构与固定身份不符、发布者 DN 不含固定的 `CN=`，或 MSIX URL 非同源 HTTPS。不会安装任何内容；请核实上游，不要改清单去接受不匹配。
- **`AppInstaller package rejected`** — MSIX 签名不是 `Valid`，或签署者不是固定发布者。不会安装。
- **`Add-AppxPackage failed … 0x80073D02`** — 其他 Store 应用占用了共享框架。结果为 `manual_required` 并列出这些应用；关闭后重跑。provider 已传 `-ForceApplicationShutdown`，仍然失败通常意味着有拒绝关闭的用户进程。
- **`Already installed`** — 重跑时的预期结果；bootstrap 绝不升级已存在的包。

成功运行会在 `report.json` 中记录解析出的版本、MSIX SHA-256、签名状态与签署者，因此浮动安装事后仍可审计。

## Windows bootstrap 锁竞争

`bootstrap.lock` 与 `install.lock` 文件可能在运行结束后继续存在于磁盘上，这是预期行为：只有持有句柄期间锁才是独占的，后续运行会复用同一路径。若获取锁失败，应等待另一个 bootstrap 进程退出后重试，不要删除锁文件来强行推进。

## Windows bootstrap 失败结果

退出码 `1` 表示至少一个组件为 `failed`、`failed_uncleaned` 或 `recovery_required`，后续组件仍会继续执行。`manual_required` 是需要人工处理的步骤而不是崩溃（例如缺少输入法 TIP 或没有可靠静默安装协议）。`-CleanupFailed` 只清理或恢复本次运行拥有且指纹匹配的路径，未知软件、AppData 与注册表项都会保留。`-DryRun` 不创建 state、report 或 lock 文件，是唯一无变更的诊断方式。

## Windows RIME 拒绝 host 或 PowerShell

```
Windows 11 build 22000 or later is required
64-bit PowerShell 7 is required
Trusted PowerShell host signature is invalid
```

Windows RIME 与 macOS 安装器分离。仅可在 Windows 11 x64 用签名有效的 PowerShell 7 x64 `pwsh.exe` 运行：

```powershell
pwsh.exe -NoProfile -File .\windows\install.ps1
```

不要使用 Windows PowerShell 5.1 或 32 位 host。不要把另一个 `pwsh.exe` 前置到 `PATH` 来规避 untrusted-host：ACL UAC fallback 故意拒绝 PATH lookup、与 `$PSHOME` 不匹配的路径、reparse path、错误 leaf name、非 Microsoft 签名。

## Windows RIME 报告 `recovery_required`

profile switch 已失败，且 Registry rollback 失败或 read-back 与原 `{ Exists, Value }` snapshot 不完全一致。保留 `install-report.json`、`state.json`、`.RimeConfig.<transaction>.previous` 与当前 Registry 证据；不要手动删除/重建 selector。应在 Windows 上核对 owner SID 与预期 root 后，再执行受管 recovery/switch。

## Windows RIME 的 control 或 Raycast component 失败

`install-report.json` 独立记录 `runtime`、profile、`switch`、`control`、`raycast`。后续 `control`/`raycast` failure 不会删除先前成功的 profile evidence。修复 report 指出的 source/destination 或用户文件冲突后重跑；`manual_required` 表示先人工审查/复制，不能覆盖用户文件。

## Windows RIME cache 或原生行为异常

Moqi stage 按 lock pin、URL、SHA-256、selection pattern、dependency、stage format、Lite/Full variant 取 identity。规则变更后旧 stage 可以安全保留但不会再被使用；不要删除未知 cache path。

便携测试不能诊断原生 Registry view、UAC、ACL inheritance、NTFS Junction recovery、Weasel deploy、跨 SID/session process control、reparse race 或 Raycast execution。请在 Windows 11 x64 执行[原生验收](architecture.zh-CN.md#windows-原生验收)，并查看[验收证据](handoff-windows-rime-native-acceptance-evidence.md)了解已有结论。最终路径检查只缩小、不会消除 residual reparse syscall race。
