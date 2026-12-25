# Windows Bootstrap 软件清单参考

[English](windows-bootstrap-packages.md) | **简体中文**

本文档逐项解释 [`windows-bootstrap/install.ps1`](../windows-bootstrap/install.ps1) 消费的软件清单。[`windows-bootstrap/packages/`](../windows-bootstrap/packages/) 下的 JSON 是唯一真源，本页说明每一项装什么、怎么验证。

运行顺序与分组：`Base` → `Core` → `Optional`。`-Profile Base|Core|Optional|All` 选择子集；`-NoOptional` 从 `All` 中去掉可选组。

外部 `format: 2` manifest 不属于这些内建 package manifest，不能混入这些组。它使用独立的
`-Profile Extension`、显式 plan hash 批准、仓库受控 provider 和受保护的 UAC/Resume
snapshot。见 [Windows Bootstrap 扩展](windows-bootstrap-extensions.zh-CN.md)。

## 执行模型

清单项必须满足完整契约，否则安装器在运行任何组件前直接报错：

| 字段 | 用途 |
| --- | --- |
| `name` | 状态与报告中使用的组件名 |
| `mode` | `winget`、`download`、`portable-handoff`、`appinstaller`、`wsl`、`font`、`rime`、`input-method`、`powershell-profile` 或 `manual` |
| `version` | 版本策略（`winget-latest-stable`、固定版本或 `manual-review`） |
| `architecture` | `x64` 或 `all` |
| `silentInstallArgs` | 非交互参数数组 |
| `uninstallCommand` | `{ type, args }`；卸载时替换 `{wingetId}` |
| `source` | 软件来源 |
| `checksum` | 完整性/验证策略 |
| `verification` | `{ type, ... }` 验证元数据 |
| `wingetId` | `mode: winget` 时必填；受控 portable handoff 保留其参考包 ID |
| `wingetSource` | 可选 WinGet 源覆盖：`winget`（默认）或 `msstore` |
| `url` | `mode: download` 与 `mode: portable-handoff` 时必填；精确 HTTPS artifact 直链 |
| `installerType` | 仅元数据（`nsis`、`inno` 等）；静默参数在 `silentInstallArgs` |
| `installLocation` | 期望的绝对安装目录（如 `D:\Program Files\Git`）；D 盘策略命中时通过 WinGet `--location` 传递 |
| `locationSupport` | `inno`、`msi`、`nsis`、`exe`、`portable` 或 `none`；`none` 表示该项不传 `--location` |
| `locationProbe` | 期望目录与回退目录下核对的实际文件，用于报告真实安装位置 |
| `installVolume` | AppInstaller 包卷存储路径（`Drive:\WindowsApps`）；D 盘策略命中时通过 `Add-AppxPackage -Volume` 传入 |
| `cleanupMode` | `winget-uninstall-if-new`、`owned-files-only`、`backup-restore` 或 `manual` |
| `executionContext` | `elevated`（默认）或 `user`；user 项在 UAC 前运行，通过 SID/run-ID 绑定 handoff 导入 |
| `portableDirectory` | `portable-handoff` 必填；位于 `-PortableAppsRoot` 下的安全相对目录 |
| `reason` | `manual` 项必填；portable-handoff 用它说明未自动化 GUI 的边界 |

模式行为：

- `winget` — 先 `winget list --id <id> --exact`。已安装 → `completed`，绝不改动。否则 `winget install --id <id> --exact --source <winget|msstore> <silentInstallArgs>`，再复查。源默认 `winget`；`wingetSource: msstore`（或 `source: msstore:<productId>` 前缀）选择 Microsoft Store 源，用于 Raycast。已有软件绝不卸载或升级。
- 失败清理 — 安装失败但包已注册时，`cleanupMode: winget-uninstall-if-new` 立即卸载：卸载成功记 `failed_cleaned`，否则 `failed_uncleaned`。
- 超时 — WinGet 安装与卸载都有上限（安装 900 秒、卸载 300 秒）。卡死的进程树会被终止并记为失败，而不是阻塞整个运行。
- `download` — 固定直链下载。安装器按 `silentInstallArgs` 运行并设 900 秒上限，随后最多轮询 60 秒等待卸载注册表项。若清单声明 `installLocation` 且 `locationSupport: nsis`，安装器会在参数末尾追加 `/D=<path>`；参数组装器会保持 `/D=` 无引号，即使 Program Files 路径包含空格。失败时 `cleanupMode: download-uninstall-if-new` 调用已注册卸载器；未完成项保留在失败列表里，`-CleanupFailed` 可重试。
- `portable-handoff` — 普通用户阶段下载固定 HTTPS PortableApps artifact、校验 SHA-256，然后记录 `manual_required`；绝不调用未经验证的 silent switch。只有显式传 `-LaunchPortableHandoff -PortableAppsRoot <root>` 才会打开已验证的交互安装器；用户完成后，显式传 `-ConfirmPortableHandoff -PortableAppsRoot <root>`，并且预期 launcher 与 core EXE 都存在，才可能记 `completed`。下载缓存位于当前用户 `%LOCALAPPDATA%\WindowsBootstrap\UserPhase\<runId>`；清理绝不删除用户选定的 PortableApps 目标目录。
- `appinstaller` — 用于没有稳定哈希的滚动 AppInstaller/MSIX 源。需要 `uri`、`packageName` 与 `publisher`，且 `silentInstallArgs` 必须为空。安装器解析 feed、断言包身份/架构/发布者、要求 MSIX 签名由固定发布者签发且为 `Valid`、先安装依赖，最后用 `Get-AppxPackage` 复核。可选 `installVolume` 在 D 盘策略命中时指定 Appx 包卷。详见 [Dia 小节](#appinstaller-项--dia-browser)。
- `manual` — 不安装、不下载。记录为 `manual_required` 并附 `reason`，运行继续。
- 普通用户阶段 — 从非提权终端启动 `Run`/`Resume` 时，先只执行 `executionContext: user` 项，再启动管理员 child。源 phase 必须是 non-admin、session ≥1、Medium Mandatory Level；handoff 根目录和文件必须使用受保护 DACL，且仅 owner 与 `SYSTEM` 可访问。child 要求当前 SID、run ID、profile、时间戳、逐项结果集合，以及覆盖全部选中 manifest 项的 canonical SHA-256 全部匹配；随后 Spotify 必须通过 elevated 侧 `winget list` 实况复核才记录成功。已提权启动时无法安全降权，因此 user 项保持 `manual_required`，不会在错误 token 下运行。
- 其他模式（WSL、字体、RIME 桥接、输入法、托管 profile）由专门的 bootstrap 函数执行。

运行结束的 `final-verification` 检查 `git.exe`、`pwsh.exe`、`wt.exe`、WSL 2 Ubuntu 实况、托管 PowerShell profile 区块，以及 Font、RIME（ice、mint、moqi）、输入法、profile 组件的存活状态。

## 选择与卸载

可选项不必整组装，可以按需选择。所有模式互斥；一个都不传时保持原行为：安装整个可选组。

| 模式 | 参数 | 效果 |
| --- | --- | --- |
| 不选择 | *（不传参数）* | 安装所选 profile 的全部可选项 |
| 指定 | `-OptionalItem 'GitHub.cli','Python.Python.3.14'` | 只安装指定项；接受 `name` 或 Windows 包 ID，忽略大小写，也接受逗号分隔的字符串 |
| 全选 | `-SelectAllOptional` | 安装全部可选项，等同默认 |
| 不装 | `-NoOptionalSelection` | 不安装任何可选项；base 与 core 仍照常执行 |
| 菜单 | `-InteractiveOptional` | 打印编号列表并读取选择 |

`-OptionalItem` 内也支持 `all` 与 `none` 关键字。未知或歧义条目会在安装任何内容前抛错。选择结果参与 package-plan 哈希，因此 `-PlanOnly` 会准确显示本次运行会触碰哪些包。

卸载是独立操作：`-UninstallOptional` 配合相同的选择参数，只移除选中的可选项。它绝不安装、绝不触碰 base/core 组件、绝不删除应用数据。机器范围安装的包通过 UAC 执行；用户范围安装的包必须在普通用户终端卸载，因此提权调用会把它们报告为 `manual_required` 而不是直接失败。没有自动化卸载契约的 provider（`download`、`portable-handoff`、`manual`）报告为 `manual_required`，不做猜测性删除。

```powershell
# 只安装两个可选项
.\windows-bootstrap\install.ps1 -Profile All -OptionalItem 'Node.js LTS','GitHub CLI'

# 只查看计划，不改动机器
.\windows-bootstrap\install.ps1 -Profile All -OptionalItem 'Node.js LTS' -PlanOnly

# 卸载一个可选项
.\windows-bootstrap\install.ps1 -Profile Optional -UninstallOptional -OptionalItem 'InputTip'
```

## Base 组 — `base.json`

| 项目 | WinGet ID | 静默参数 | 验证方式 | 清理 |
| --- | --- | --- | --- | --- |
| Git | `Git.Git` | `--silent --accept-source-agreements --accept-package-agreements --disable-interactivity` | `winget list`；最终检查运行 `git.exe --version` | uninstall-if-new |
| PowerShell 7 | `Microsoft.PowerShell` | 同上 | `winget list`；最终检查要求 `pwsh.exe` 主版本 ≥ 7 | uninstall-if-new |
| Windows Terminal | `Microsoft.WindowsTerminal` | 同上 | `winget list`；最终检查运行 `wt.exe --version` | uninstall-if-new |
| lazygit | `JesseDuffield.lazygit` | 同上 | `winget list` | uninstall-if-new |

## Core 组 — `core.json`

| 项目 | 模式 | 来源 / 动作 | 验证 | 清理 |
| --- | --- | --- | --- | --- |
| WSL 2 + Ubuntu LTS | `wsl` | `wsl --install --distribution Ubuntu-24.04 --no-launch`，再设默认版本 2 | `wsl --list --verbose`：Ubuntu 发行版存在且为 version 2 | manual — 依赖 Windows servicing；需要重启时 bootstrap 注册一次性登录恢复任务并 `-Resume` 续跑。固件虚拟化被关闭或缺少 `VirtualMachinePlatform` 功能时，报告为 `manual_required` 并给出具体原因，而不是笼统的安装失败 |
| JetBrains Mono Nerd Font | `font` | 固定 `v3.5.1` 发布包，`sha256:fab782a66f7d3019da64f6572db9fc5d3a4bcb19f9fa13e2d8a62e3693d6396e` | 选中的 TTF 文件位于 `%LOCALAPPDATA%\Microsoft\Windows\Fonts`，且每个都在 `HKCU\...\Fonts` 中以**绝对路径**注册 | owned-files-only |
| Mint RIME | `rime` | 调 `windows/install.ps1 -InitialProfile mint -DeployMode Quiet -NoRaycast` | 本次调用新写出的 `install-report.json`（时间窗 + SHA-256）、**ice、mint、moqi 三个方案**均为 `completed`、根目录/Junction 匹配 | manual |
| Mint 默认输入法 | `input-method` | 当前用户语言列表 | 存在 Weasel TIP（GUID `{A3F4CDED-…}` 或扁平 `0804:E02…0804` 两种形式），英文项保留，默认输入法覆盖项指向该 TIP | manual |
| PowerShell profiles | `powershell-profile` | [`windows-bootstrap/config/powershell/profile.ps1`](../windows-bootstrap/config/powershell/profile.ps1) 受管区块 | Windows PowerShell 5.1 与 PowerShell 7 profile 文件中都存在精确的受管区块 | backup-restore |

WSL 检测会刻意信任 `Win32_ComputerSystem.HypervisorPresent`：一旦 Hyper-V 或基于虚拟化的安全接管了 CPU，`Win32_Processor.VirtualizationFirmwareEnabled` 就会报 `False`，即使虚拟化其实可用；只看这个标志会把健康的机器误判成「需要进 BIOS 开 VT-x」。当 DISM PowerShell 模块不可用（部分机器上会报 `Class not registered`）时，改为从 `dism.exe /online /get-features /format:table` 读取 `VirtualMachinePlatform` 状态。

RIME 组件默认安装 **ice、mint、moqi** 三个方案。provider 刻意不传 `-Profiles`：`pwsh -File` 对多值参数只绑定第一个 token，而逗号连接的 `ice,mint,moqi` 又会被安装器的 `ValidateSet` 拒绝，所以直接使用 `windows/install.ps1` 的默认值（三者全装），初始激活方案仍为 mint。完成判定要求报告里三个方案都是 `completed`，缺一个即视为未完成。

`powershell-profile` 组件还会做两项让 profile 真正能加载的主机修复：

- **执行策略** — Windows PowerShell 5.1 默认 `Restricted`，受管 profile 根本无法加载，每个 5.1 会话都会报 `running scripts is disabled`。安装器在 `CurrentUser` 作用域为两个 shell 设置 `RemoteSigned`（`HKCU\Software\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell` 与 `..._7`），并记录原值。它绝不写 `LocalMachine`，也绝不触碰属于管理员或域 GPO 的 `MachinePolicy`/`UserPolicy`。
- **Windows Terminal 外观** — 安装 `Catppuccin Mocha` 配色（背景 `#1E1E2E`），在 `profiles.defaults` 中启用它，并应用参考配置的字体块（10pt、`extra-black`、cellHeight `1.2`）以及光标形状、透明度、亚克力与内边距。字体名会从已安装家族中探测（`JetBrainsMono NFM`、`JetBrainsMono Nerd Font Mono` 等），而不是硬编码——固定版本的 Nerd Fonts 归档注册的是缩写家族名，名字对不上会让 Windows Terminal 报 `unable to find the following fonts`。设置文件是解析后重新输出的，而不是字符串补丁，因此未知键、profile 列表与快捷键都会保留；若文件不是纯 JSON（例如含注释），该步骤报告 `manual_required` 而不是强行改写。
- **Windows Terminal 默认 profile** — 把 `defaultProfile` 指向 PowerShell 7。

profile 区块本身写成版本容错：`-PredictionSource` 会先做能力检测，因为 Windows PowerShell 5.1 自带的 PSReadLine 没有该参数（而且这种参数绑定错误无法用 `-ErrorAction` 抑制）；PSReadLine 的美化调用包在 `try`/`catch` 内，因此在缺少虚拟终端支持的宿主里 profile 依然能加载。

WSL 检测会刻意信任 `Win32_ComputerSystem.HypervisorPresent`：一旦 Hyper-V 或基于虚拟化的安全接管了 CPU，`Win32_Processor.VirtualizationFirmwareEnabled` 就会报 `False`，即使虚拟化其实可用；只看这个标志会把健康的机器误判成「需要进 BIOS 开 VT-x」。当 DISM PowerShell 模块不可用（部分机器上会报 `Class not registered`）时，改为从 `dism.exe /online /get-features /format:table` 读取 `VirtualMachinePlatform` 状态。

## Optional 组 — `optional.json`

WinGet 项 — 相同静默参数，用 `winget list` 验证，清理 `winget-uninstall-if-new`：

| 项目 | WinGet ID |
| --- | --- |
| Obsidian | `Obsidian.Obsidian` |
| Typora | `appmakes.Typora` |
| Thunderbird | `Mozilla.Thunderbird` — `D:\Program Files\Mozilla Thunderbird` |
| Telegram | `Telegram.TelegramDesktop` |
| Steam | `Valve.Steam` |
| CC-Switch | `farion1231.CC-Switch` |
| Clash Verge Rev | `ClashVergeRev.ClashVergeRev` |
| Zen Browser | `Zen-Team.Zen-Browser` — `D:\Program Files\Zen Browser` |
| Raycast | `9PFXXSHC64H3`（Microsoft Store 源） |
| 百度网盘 | `Baidu.BaiduNetdisk` |
| 夸克网盘 | `Alibaba.QuarkCloudDrive` |
| 欧路词典 | `EuSoft.Eudic` |
| Visual Studio Code | `Microsoft.VisualStudioCode` |
| PyCharm Community Edition | `JetBrains.PyCharm.Community` |
| Firefox | `Mozilla.Firefox` |
| Microsoft Edge | `Microsoft.Edge` |
| Google Chrome | `Google.Chrome` |
| Python 3.14 | `Python.Python.3.14` |
| Node.js LTS | `OpenJS.NodeJS.LTS` |
| GitHub CLI | `GitHub.cli` — `D:\Program Files\GitHub CLI` |
| 7-Zip | `7zip.7zip` |
| Notepad4 | `zufuliu.notepad4`（[GitHub](https://github.com/zufuliu/notepad4)） |
| SumatraPDF | `SumatraPDF.SumatraPDF`（[GitHub](https://github.com/sumatrapdfreader/sumatrapdf)） |
| Quicker | `LiErHeXun.Quicker` |
| PixPin | `PixPin.PixPin` |
| Geek Uninstaller | `GeekUninstaller.GeekUninstaller` |
| Spotify | `Spotify.Spotify` — 仅普通用户阶段，`--scope user` |
| InputTip | `abgox.InputTip` — 仅普通用户阶段，`--scope user`，便携 EXE |
| Codex CLI | `OpenAI.Codex` — 机器范围，便携 ZIP，`D:\Program Files\Codex CLI` |
| Claude Code | `Anthropic.ClaudeCode` — 机器范围，便携 EXE，`D:\Program Files\Claude Code` |
| OpenCode CLI | `Anomaly.OpenCode` — 机器范围，便携 ZIP，`D:\Program Files\OpenCode CLI` |
| Pi CLI | `EarendilWorks.pi` — 机器范围，便携 ZIP，`D:\Program Files\Pi CLI` |
| oh-my-pi | `can1357.oh-my-pi` — 机器范围，便携 EXE，`D:\Program Files\oh-my-pi` |

### AppInstaller 项 — `Dia Browser`

The Browser Company 在 Windows 上只提供滚动的 AppInstaller：[`Dia.x64.appinstaller`](https://releases.diabrowser.com/windows/release/Dia.x64.appinstaller) 当前解析为 1.9.0.292，而带版本的 MSIX URL 每次发布都会变化。没有 WinGet 包，也没有可固定稳定 SHA-256 的版本化安装器，因此该项使用 `mode: appinstaller`，而不是固定直链下载。

信任模型是**签名固定、版本浮动**：

1. 通过 HTTPS 获取 feed，并要求 appinstaller 的主机与该项的 `uri` 一致。
2. 断言 feed 中 `MainPackage` 的身份：`Name` 精确匹配、`ProcessorArchitecture` 符合声明、`Publisher` DN 包含固定的 `CN=` 组织（子串匹配，因为证书颁发机构会重排 RDN 顺序）。
3. 要求解析出的 MSIX URL 与 feed 同源，且版本号是合规的点分数字版本。
4. 下载 MSIX，要求 `Get-AuthenticodeSignature` 报告 `Valid`，并要求签署者主题包含固定的 `CN=`。
5. 先安装声明的依赖，再用 `-DependencyPath` 与 `-ForceApplicationShutdown` 安装主包，最后用 `Get-AppxPackage` 复核。若声明 `installVolume`，安装器通过 `Get-AppxVolume` 或 `Add-AppxVolume` 解析 `Drive:\WindowsApps`，并将返回的卷传给 `Add-AppxPackage -Volume`。

框架依赖由各自的厂商签名（例如 `Microsoft.VCLibs.140.00.UWPDesktop` 由 Microsoft 签名），因此只校验签名有效性，绝不套用应用自身的固定发布者。

报告会记录解析出的版本、MSIX SHA-256、签名状态与签署者，因此浮动的安装事后仍可审计，尽管哈希不是准入条件。任一步被拒即 `failed_uncleaned` 且不做任何安装。已存在的包会短路为 `completed` / `Already installed`，bootstrap 绝不在用户背后升级或移动它；报告包含其当前安装位置。若部署因 `0x80073D02` 失败（有其他应用占用共享框架），结果为 `manual_required` 并列出需关闭的应用。卸载不在范围内（`cleanupMode: manual`）。

Dia Browser 声明 `installVolume: D:\WindowsApps`。当 `D:` 满足磁盘策略时，bootstrap 注册或复用该包卷并把 MSIX 装到那里；若 `D:` 不符合条件，则使用 Windows 默认包卷。只有实际请求了 D 盘卷时才在报告中记录 `attemptedLocation`，并始终记录 `Get-AppxPackage` 返回的 `actualLocation`。已有包不会被移动到 D 盘。Appx 包卷必须使用 `Drive:\WindowsApps` 布局，因此按用户安装的 MSIX 包不能放进 `D:\Program Files`。

InputTip 是单文件便携 AutoHotkey 程序，通过鼠标指针样式指示当前输入法状态。它的清单项带有 `inputTipConfig` 配置块，因此安装时会一并打开让它真正生效的两项设置：

| 设置 | 写入值 | 效果 |
| --- | --- | --- |
| `cursorActive` | `1` | 用按状态区分的彩色光标替换系统光标 |
| `launchAtStartup` | `2` | 通过启动文件夹快捷方式随 Windows 启动 |

bootstrap 会先停止正在运行的 `InputTip.exe`，只改写 `data/config.ini` 中这两个键（文件中其它设置原样保留），在用户启动文件夹创建指向便携 exe 的 `abgox.InputTip.lnk`，然后重启进程并确认它持续运行。全新安装与「已安装后重跑」都会应用配置，因此不会把已有安装静默留在关闭状态。

InputTip 每次启动都会用 `FileInstall` 的覆盖标志把 `InputTip.updater.exe` 释放到 `%TEMP%`。如果上次启动被中断、留下了旧副本，这次调用会失败并报 `Error: Failed … FileInstall("InputTip.updater.exe", A_Temp "/abgox.InputTip.updater.exe", 1)`，进程会在光标生效前退出——表现出来就像「InputTip 没有随 Windows 启动」，即使启动项本身完全正确。因此 bootstrap 会在启动前清除这个残留副本，并用一段短时间窗采样进程存活，而不是只检查一次，因为该失败会在第一秒内退出。

光标样式通过 Win32 `SetSystemCursor` API 应用，而不是写 `HKCU\Control Panel\Cursors` 注册表值，所以功能生效时注册表里仍显示 Windows 默认值。验证应查看实时光标句柄，而不是注册表。

### 未签名程序与智能应用控制

`InputTip.exe` 没有数字签名。当主机启用了智能应用控制（`HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy` → `VerifiedAndReputablePolicyState = 1`）时，Windows 会在启动阶段以 `An Application Control policy has blocked this file` 拒绝它；Python 的 `pip.exe` 等其它未签名启动器同理。这属于主机安全设置，不是安装失败：`winget` 仍显示已安装，bootstrap 也只验证 WinGet 注册状态，因此同样报告为已安装。

该拦截基于文件信誉判定，与路径无关——把同一个二进制复制到 `%TEMP%` 或 `C:\ProgramData` 也无法绕过。有签名的程序（`python.exe`、`node.exe`、`gh.exe`）以及长期存在、已有信誉的未签名程序（如 Weasel 的启动器）仍可运行。

bootstrap 每次 `Run`/`Resume` 都会读取该注册表值，并在 preflight 阶段记录一条 `smart-app-control` 结果。它**不会**自行更改该设置。需要关闭时显式传入开关：

```powershell
.\windows-bootstrap\install.ps1 -Profile All -DisableSmartAppControl
```

带上该开关时，安装器会写入 `VerifiedAndReputablePolicyState = 0`、执行 `CiTool.exe -r` 刷新生效策略、重新读取该值，并把原值与 CiTool 退出码记入报告。不带开关时，enforced 状态会报告为 `manual_required`，避免把策略拦截误当成安装损坏。

请把它当作一次明确的安全权衡：智能应用控制属于主机安全边界，在较旧的 Windows 版本上重新开启需要重置系统。建议按机器逐台决定，而不是在全局默认打开。

对可选组的影响：策略生效期间，启动器未签名的包可能安装成功却无法启动。

## 普通用户特殊项

| 项目 | 模式 / 来源 | 默认结果 | 完成边界 |
| --- | --- | --- | --- |
| Spotify | `winget:Spotify.Spotify`，`--scope user` | 仅在普通用户安装且管理员侧 `winget list` 复核后为 `completed` | 必须从 normal、medium-integrity 桌面终端启动；WinGet 安装器拒绝管理员 token。 |
| PotPlayer | `portable-handoff`，PortableApps.com `PotPlayerPortable_1.7.22980.paf.exe` | 下载 + SHA-256 校验后为 `manual_required` | 不声称 silent extraction。用户显式启动已验证 GUI 安装器，在 `-PortableAppsRoot` 下选目标目录，随后显式确认 launcher/core-EXE 布局。 |

官方 `Daum.PotPlayer` WinGet/NSIS 路线仍不自动化：guest 中 `/S` 及 override 参数都会卡住。PortableApps.com 页面说明该包“with permission from publisher”，并发布 SHA-256 `9c6b0364be94af7bbd117dd05df7485dfd965ee8785e44af6a0129c745f21913`；bootstrap 同时固定 HTTPS URL 与该 hash。这是受控交互 handoff，不是声称存在 Kakao 一方 portable 发行包，也不是无人值守安装。

PotPlayer 显式 handoff 命令（从 normal、非提权桌面终端运行）：

```powershell
# 仅下载+校验，不启动安装器。
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps'

# 显式打开已验证 GUI 安装器；在 UI 中选择 D:\PortableApps\PotPlayerPortable。
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -LaunchPortableHandoff

# 安装器退出后，核验 launcher/core 文件并记录完成。
.\windows-bootstrap\install.ps1 -Profile Optional -PortableAppsRoot 'D:\PortableApps' -ConfirmPortableHandoff
```

## 固定直链下载项 — `dwall`

| 项目 | 版本 | URL | SHA-256 | 静默参数 | 验证 | 清理 |
| --- | --- | --- | --- | --- | --- | --- |
| dwall | 0.2.5 | `https://github.com/dwall-rs/dwall/releases/download/v0.2.5/Dwall.Settings_0.2.5_x64-setup.exe` | `sha256:c448c0d28843523f6121d9edff7d03dd74f422b83f97d0de42b3087f3a182fee` | `/S` | 卸载注册表项 `Dwall Settings`；`D:\Program Files\dwall`（`Dwall Settings.exe`） | download-uninstall-if-new |

`dwall` 声明 `installLocation: D:\Program Files\dwall`、`locationSupport: nsis` 与 `locationProbe: Dwall Settings.exe`。其 Tauri NSIS 安装器默认为 `CurrentUser` 模式，静默安装时会采用 `/D=`；原始 `/D=` 参数路径确保含空格的 Program Files 位置保持无引号形式，符合 NSIS 要求。若主机的 D 盘不符合条件，则在系统盘使用相同相对路径（`C:\Program Files\dwall`）。

## 安装位置策略

当 `D:` 是本地固定磁盘（`DriveType 3`）且剩余空间不少于 10 GB 时，各组件按 provider 机制定向到 D 盘：WinGet 项使用 `--location`，声明 `locationSupport: nsis` 的固定直链项使用 `/D=<path>`，声明 `installVolume` 的 AppInstaller 项使用位于 `Drive:\WindowsApps` 的 Appx 包卷。否则文件路径项回退到系统盘上的同一相对路径，AppInstaller 项使用默认包卷。忽略该请求的安装器仍会正常安装，运行时记录 `attemptedLocation`，并在 `locationProbe` 命中时记录 `actualLocation`——报告不会声称未发生的迁移。Git、Visual Studio Code、PyCharm Community Edition、Firefox、7-Zip、Notepad4、SumatraPDF、Quicker、PixPin、Thunderbird、Zen Browser、GitHub CLI、Codex CLI、Claude Code、OpenCode CLI、Pi CLI 与 oh-my-pi 是已验证试点。`dwall` 与 Dia Browser 已声明 D 盘定向契约；这两项的原生 guest 验收仍待进行。

Git、Visual Studio Code、PyCharm 安装器仍需 `--scope machine`；其余声明位置偏好的项使用各自已在 guest 验证的 scope 契约。上述试点均解析到 `D:\Program Files\...`。Chrome 忽略了请求位置，Python 的 Burn 安装器在探测中改写了它，因此两项不声明 `installLocation`；Edge 保持 Windows 管理的默认位置。

Python 3.14、Node.js LTS 与 GitHub CLI 均按机器范围安装。WinGet 的 Python manifest 会向 Burn 安装器传入 `InstallAllUsers=1 PrependPath=1`，Node.js 与 GitHub CLI 的 MSI 会把命令目录写入机器 `PATH`。Codex CLI、Claude Code、OpenCode CLI、Pi CLI 与 oh-my-pi 使用机器范围的 WinGet 便携 ZIP/EXE 包，命令入口同样写入机器 `PATH`。bootstrap 只验证 WinGet 注册状态；运行后请打开新终端，才能继承更新后的机器环境。

## 修改清单

- 必须补齐全部契约字段；`windows-bootstrap/tests/run.ps1` 内含清单契约回归（缺字段、不支持的架构、缺 WinGet ID）。
- 只有当 package ID、静默安装、验证、静默卸载全部固定并通过测试后，才把 `manual` 项升级为 `winget`；仅 Microsoft Store 有货的产品使用 `wingetSource: msstore`。user-scope 包必须声明 `executionContext: user` 与 `--scope user`，不得从已提权进程尝试 reverse UAC。
- 固定直链项必须提供 HTTPS `url`、`sha256:` 校验值、`registry-uninstall` 卸载契约与 `uninstall-registry` 验证显示名；测试覆盖契约与命令行解析。声明 `installLocation` 的 download 项必须同时声明 NSIS 安装器、`locationSupport: nsis` 与 `locationProbe`。
- `appinstaller` 项可声明 `installVolume`，且必须是 `Drive:\WindowsApps` 形式的包卷路径。
- `portable-handoff` 必须提供 HTTPS、固定 SHA-256、`executionContext: user`、`uninstallCommand.type: manual`、安全相对 `portableDirectory` 以及安全相对 launcher/core-executable 布局路径。在存在独立验收过的无人值守安装器契约前，不得增加 silent 参数。
- 固定发布来源（如字体包）必须带精确 URL 与 SHA-256；WinGet 项依赖 WinGet 源与签名校验。
