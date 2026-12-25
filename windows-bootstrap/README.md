# Windows Bootstrap

独立 Windows 11 x64 初始化器。它不修改 macOS `install.sh`。

入口：

```powershell
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1
```

如果系统提示 `running scripts is disabled on this system`（Windows 默认执行策略 Restricted），用仓库自带的启动器，或在当前会话临时放行：

根目录入口 `./bootstrap.sh`（Git Bash/MSYS2/Cygwin）、`bootstrap.cmd`（Windows cmd/资源管理器）与 `bootstrap.ps1` 都会转发到这里（优先 `pwsh.exe`，缺失时回退 `powershell.exe`，并自动加 `-ExecutionPolicy Bypass`）；Linux/WSL 下的 `bootstrap.sh` 走 `linux/install.sh`。

管理员权限：`Run`/`Resume`/`Verify`/`CleanupFailed` 需要管理员；`-UninstallOptional` 仅当选中项包含机器范围包时才提权。普通用户窗口的 `Run`/`Resume` 会先运行清单中 `executionContext: user` 的项目（当前是 Spotify、InputTip 与 PotPlayer PortableApps handoff），再通过 UAC 启动管理员 child，保留参数与 run ID 并透传退出码。normal-user phase 必须是同一 SID 的非管理员、session ≥1、Medium token；handoff 的 run ID、profile、时间戳、全部选中 manifest 项的 canonical SHA-256 和逐项结果都要匹配。`%LOCALAPPDATA%\WindowsBootstrap\UserPhase\<runId>` 与 `handoff.json` 必须为受保护 DACL，且仅 owner SID 与 `SYSTEM` 有 FullControl。child 再以 elevated token 实况复核 Spotify `winget list`。已在管理员窗口启动时不会尝试 reverse UAC，user 项明确记为 `manual_required`。`Verify`/`CleanupFailed` 仍直接提权；`-DryRun` 与 `-Report` 是只读操作，不提权；`-NoElevate` 可关闭自动提权（沿用原来的 `Administrator privileges are required` 报错）。

运行反馈：每个组件打印 `[i/N] 名称 ...` 与 `[i/N] 名称 - 状态 (耗时)`；交互终端会同步显示 `Write-Progress` 进度条。长任务（winget 下载、dwall 安装器、RIME/Weasel 部署）的子进程输出会实时写入 `<StateRoot>\logs\bootstrap.log`，报告里带 `logPath`。`-Quiet` 只保留日志（不打印进度行），`-NoProgress` 关闭进度条但保留文本行；`-PassThru` 时 stdout 保持纯 JSON。

```batch
:: 免执行策略启动（非管理员窗口会自动申请提权）
.\windows-bootstrap\install.cmd -DryRun
```

```powershell
# 只在当前进程生效，不修改系统策略
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\windows-bootstrap\install.ps1 -DryRun

# 或用参数直接绕过
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows-bootstrap\install.ps1 -DryRun
```

诊断：

```powershell
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -DryRun
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Profile Base -DryRun
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Verify
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Report
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -CleanupFailed
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Resume

# PotPlayer: default only downloads and SHA-256 checks PortableApps package.
# GUI launch and completion are separate explicit user actions.
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps'
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -LaunchPortableHandoff
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -ConfirmPortableHandoff
```

## 可选组件与卸载

可选项默认整组安装，也可以只装需要的、全装或不装：

```powershell
# 只装两个可选项（接受名称或 WinGet ID）
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -OptionalItem 'Node.js LTS','GitHub CLI'

# 显式全选 / 显式不装
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -SelectAllOptional
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -NoOptionalSelection

# 交互式菜单（重定向输入时自动选择「不装」，不会卡住无人值守运行）
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -InteractiveOptional

# 卸载：选择 / 全选
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -UninstallOptional -OptionalItem 'InputTip'
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1 -UninstallOptional -SelectAllOptional
```

选择模式互斥，未知条目会在安装任何内容前报错；选择结果计入 package-plan 哈希，`-PlanOnly` 可预览。卸载只处理可选项：机器范围的包走 UAC，用户范围的包必须在普通用户终端卸载（提权调用会报 `manual_required`）；没有自动化卸载契约的 provider 同样报 `manual_required`，不做猜测性删除。

## 宿主修复

- **执行策略**：Windows PowerShell 5.1 默认 `Restricted`，受管 profile 无法加载。安装器在 `CurrentUser` 作用域为 5.1 与 7 设置 `RemoteSigned` 并记录原值，绝不写 `LocalMachine` 或 GPO 范围。
- **Windows Terminal**：合并 `Catppuccin Mocha` 配色（背景 `#1E1E2E`）、参考字体块 `JetBrainsMono Nerd Font Mono` 10pt，并把 `defaultProfile` 指向 PowerShell 7。设置文件解析后重新输出，未知键与快捷键保留；含注释的非纯 JSON 会报 `manual_required`。
- **Smart App Control**：每次 preflight 读取 `VerifiedAndReputablePolicyState`。默认**不修改**，enforced 状态报告为 `manual_required`；显式传 `-DisableSmartAppControl` 才写入 `0` 并执行 `CiTool.exe -r`，报告记录原值。该操作在较旧 Windows 版本上不可逆。

## 外部扩展

受限的外部软件接口使用独立 `-Profile Extension`，不能混入内建
`Base`/`Core`/`Optional`/`All`。先用 `-PlanOnly` 输出并人工检查 package-plan hash，
再用匹配的 `-ApprovePlan` 执行。外部 manifest 只能声明仓库 allowlist 中的 `winget`
或 `manual` provider；它不能携带命令、脚本、下载 URL 或自定义安装参数。normal-user
phase、UAC child、Resume 和 Verify 只使用
`%LOCALAPPDATA%\WindowsBootstrap\UserPhase\<runId>\package-plan.json` 中受保护的
snapshot，不重新读取原始 manifest。完整 schema、模板、approval 和 provenance 规则见
[扩展指南](../docs/windows-bootstrap-extensions.zh-CN.md)。

设计约束：

- 仅 Windows 11 x64；machine phase 需要管理员 PowerShell，normal-user phase 必须从同一用户的 Medium-integrity 桌面终端启动。
- 组件失败后继续，状态与报告持久化到 `%ProgramData%\WindowsBootstrap`。
- WSL 重启通过一次性登录恢复任务续跑；完成后删除任务。
- WinGet/msstore 只执行 manifest 中有明确 ID 的静默安装；Raycast 走 Microsoft Store 源。Spotify 与 InputTip 固定为 normal-user `--scope user` 阶段，绝不在管理员 token 下启动；只有 protected handoff 导入和 elevated `winget list` 都通过才记为 completed。PotPlayer 采用 PortableApps.com 固定 HTTPS URL + SHA-256 的交互 handoff：默认只下载/校验，绝不伪造静默成功或模拟 GUI。
- 直链项（dwall）使用固定 HTTPS URL + SHA-256 + 静默参数；安装/卸载都设超时，安装后轮询注册表确认，失败时尝试调用已注册卸载器。dwall 声明 `D:\Program Files\dwall`，安装时追加无引号的 NSIS `/D=` 参数，报告记录 `attemptedLocation`/`actualLocation`。
- D 盘优先：本地固定 D 盘且剩余空间 ≥10 GB 时，带 `installLocation` 的 WinGet 项通过 `--location`、NSIS 直链项通过 `/D=`、带 `installVolume` 的 AppInstaller 项通过 `Drive:\WindowsApps` 包卷尝试装到 D 盘，否则回退系统盘或默认包卷；报告记录 `attemptedLocation`/`actualLocation`，安装器忽略请求时如实反映。
- **字体**：JetBrains Mono Nerd Font 复制到 `%LOCALAPPDATA%\Microsoft\Windows\Fonts`，并在 `HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts` 以**绝对路径**注册（裸文件名无法被 Windows 加载，旧版条目会被自动修复）；随后用 `AddFontResourceW` 让当前会话立即可用。Terminal 的字体名从已安装家族中探测，避免写到不存在的家族。
- PowerShell 5.1/7 profile 只替换受管区块，先备份，保留用户内容；同时修复 CurrentUser 执行策略并合并 Terminal 外观。
- RIME 默认安装 ice、mint、moqi 三个方案（初始激活 mint）；缺少中文语言或输入法 tip 时报告人工处理，不删除已有输入法。
- **AppInstaller（Dia Browser）**：针对没有稳定哈希的滚动 MSIX 源。只信任固定发布者签名 + 结构断言（同源 HTTPS、包名、架构、`CN=`），版本随上游浮动；报告记录实际版本与 SHA-256 作为审计证据。Dia Browser 声明 `installVolume: D:\WindowsApps`：D 盘策略命中时通过 `Get-AppxVolume`/`Add-AppxVolume` 复用或创建包卷，并用 `Add-AppxPackage -Volume` 安装，报告记录 `attemptedLocation`/`actualLocation`。安装失败（签名不符、非本源、`0x80073D02` 占用）一律不落盘或明确报 `manual_required`，绝不升级或移动已安装的包。
- 不配置系统代理、WinHTTP、Git identity、SSH key 或自定义环境变量。
- 清理只删除本次运行记录的 owned paths；不卸载既有软件、不删除未知 AppData/注册表。显式 `-UninstallOptional` 是独立操作，只移除选中的可选项。PotPlayer PortableApps 目标目录始终归用户所有，不属于 bootstrap cleanup。

内建软件清单（每项的 WinGet ID、静默参数、验证方式、manual 原因）见 [`../docs/windows-bootstrap-packages.zh-CN.md`](../docs/windows-bootstrap-packages.zh-CN.md)。外部扩展 schema、模板和安全边界见 [`../docs/windows-bootstrap-extensions.zh-CN.md`](../docs/windows-bootstrap-extensions.zh-CN.md)。
