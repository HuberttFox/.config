# dotfiles 引导配置

[English](README.md) | **简体中文**

macOS 引导配置仓库，应放置在 `~/.config`。`install.sh` 管理 Homebrew 软件包及 Shell、终端、开发 CLI 工具的仓库自有配置。独立的平台入口位于 [`windows-bootstrap/`](windows-bootstrap/)（无人值守 Windows 11 引导）、[`windows/`](windows/)（RIME profile 部署）与 [`linux/`](linux/)（仅服务器的 Ubuntu LTS/Debian 与 WSL2 Ubuntu），它们都绝不通过 `install.sh` 运行。详见 [docs/](docs/)。

## 快速开始

```bash
# 安装全部保留组件
./install.sh

# 指定组件
./install.sh --only zsh,tmux,fzf

# 排除组件
./install.sh --skip tmux,yazi

# 仅安装 AI 编码代理
./install.sh --only opencode,codex,claude-code,pi,oh-my-pi

# 自动化安全模式：绝不询问或更改登录 Shell
./install.sh --no-shell-switch

# 回滚最近一次安装
./install.sh --rollback latest
```

安装器按 `安装软件包 → 应用配置 → 验证` 执行，并将每次文件与符号链接变更记入事务。完整流程与回滚语义见 [docs/architecture.zh-CN.md](docs/architecture.zh-CN.md)。

## 入口脚本

三个等价的根目录启动器会自动判断当前平台并调用对应安装器；按你手边的 Shell 任选其一：

| 脚本 | 运行环境 | 分发目标 |
| --- | --- | --- |
| [`bootstrap.sh`](bootstrap.sh) | macOS/Linux/WSL Shell、Windows Git Bash/MSYS2/Cygwin | macOS → `install.sh`；Linux/WSL → `linux/install.sh`；Windows Shell → `windows-bootstrap/install.ps1` |
| [`bootstrap.cmd`](bootstrap.cmd) | Windows cmd / 资源管理器 / PowerShell | → `windows-bootstrap/install.ps1`（优先 `pwsh.exe`，回退 `powershell.exe`） |
| [`bootstrap.ps1`](bootstrap.ps1) | Windows PowerShell 5.1/7；macOS/Linux 上的 PowerShell 7 | 与 `bootstrap.sh` 相同的平台路由 |

参数原样透传，例如 `./bootstrap.sh --no-shell-switch`、`bootstrap.cmd -Profile Optional -OptionalItem 'Node.js LTS'`、`pwsh -File ./bootstrap.ps1 -Profile Base`。

## Windows

Windows 11 x64 有两个独立入口，都不经过 `install.sh`：

- [`windows-bootstrap/install.ps1`](windows-bootstrap/) — 无人值守全量引导：preflight、WinGet 软件包、WSL 2 + Ubuntu LTS、固定 JetBrains Mono Nerd Font、受管 PowerShell profile 以及 RIME 步骤；支持 `Run`/`Resume`/`Verify`/`Report`/`CleanupFailed`/`DryRun`，兼容 Windows PowerShell 5.1 与 PowerShell 7。免执行策略的启动器为 [`install.cmd`](windows-bootstrap/install.cmd)。需要管理员的操作在非提权窗口会自动申请 UAC；`-DryRun` 与 `-Report` 不提权。每个组件会打印 `[i/N] 名称 - 状态 (耗时)` 进度行并显示 `Write-Progress` 进度条，长任务子进程输出实时写入 `logs\bootstrap.log`（`-Quiet`/`-NoProgress` 可降低输出；`-PassThru` 时 stdout 保持纯 JSON）。存在可用的固定 D 盘时，声明了安装位置的组件会通过 WinGet `--location` 尝试装到 D 盘，报告记录实际位置。

```powershell
pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1
```

或者用 [`windows-bootstrap/install.cmd`](windows-bootstrap/install.cmd)（带 `-ExecutionPolicy Bypass`，不需要改策略）。安装/恢复等操作请在管理员终端运行。

- [`windows/install.ps1`](windows/) — PowerShell 7 x64 的 RIME profile 部署：三个隔离 profile、固定 `RimeConfig` Junction selector 与 Raycast wrapper。

```powershell
pwsh.exe -NoProfile -File .\windows\install.ps1
```

Windows Git Bash/MSYS2/Cygwin 下，[`bootstrap.sh`](bootstrap.sh) 转发到完整 Windows bootstrap（`windows-bootstrap/install.ps1`，优先 PowerShell 7，缺失时用 Windows PowerShell 5.1）；[`bootstrap.cmd`](bootstrap.cmd) 与 [`bootstrap.ps1`](bootstrap.ps1) 是 Windows 原生入口；macOS 委派 `install.sh`，Linux/WSL 委派 `linux/install.sh`。RIME 专用入口仍可直接使用 `windows/install.ps1`。

参见 [Windows bootstrap 指南](windows-bootstrap/README.md)、[内建软件清单参考](docs/windows-bootstrap-packages.zh-CN.md)、[受限扩展指南](docs/windows-bootstrap-extensions.zh-CN.md)、[Windows RIME 指南](windows/README.zh-CN.md) 与 [原生验收证据](docs/handoff-windows-rime-native-acceptance-evidence.md)。便携测试不认证 Windows 原生 Registry、ACL、Junction、Weasel、进程隔离、reparse race 或 Raycast。

## Linux / WSL

[`linux/install.sh`](linux/) 管理 Ubuntu LTS/Debian 服务器与 WSL2 Ubuntu LTS。仅面向服务器：不包含桌面环境、GUI 应用、输入法或字体。

```bash
./linux/install.sh                      # 基础 Shell 环境 + 开发 CLI + cc-switch CLI + AI 编码 CLI
./linux/install.sh --only git,zsh,zim,tmux,fzf,starship,cc-switch-cli,gh,yazi,vim,lazygit,codex,claude-code,opencode,pi,oh-my-pi
./linux/install.sh --list
./linux/install.sh --no-shell-switch
./linux/install.sh --rollback latest
```

apt 不提供的第三方二进制（fzf、starship、cc-switch-cli、gh、yazi、lazygit、codex、claude-code、opencode、pi、oh-my-pi）按版本 + SHA-256 固定并安装到 `~/.local/bin`；Pi 的应用目录位于 `~/.local/share/pi`。组件、固定校验和、登录 Shell 行为与 WSL 说明见 [Linux 与 WSL 指南](docs/linux.zh-CN.md)。

## 组件

| 分组 | 组件 |
| --- | --- |
| Shell | `git`、`zsh`、`zim`、`fzf`、`starship`、`tmux` |
| 开发 CLI | `lazygit`、`vim`、`yazi`、`mole`、`gh` |
| AI 编码代理 | `opencode`、`codex`、`claude-code`、`pi`、`oh-my-pi` |
| 应用 | `ccswitch` |

逐组件参考（formula、tap、cask、apply/verify 行为）：[docs/components.zh-CN.md](docs/components.zh-CN.md)。

## 文档

- [docs/](docs/) — 索引
- [架构](docs/architecture.zh-CN.md) — 安装流程、组件模型、事务、Zsh 策略
- [组件](docs/components.zh-CN.md) — 逐组件软件包与配置参考
- [开发](docs/development.zh-CN.md) — 环境、验证、Bash 风格、组件编写
- [故障排查](docs/troubleshooting.zh-CN.md) — 常见失败与修复
- [密钥](docs/secrets.zh-CN.md) — `.env` 约定、渲染器、安全规则
- [Windows bootstrap](windows-bootstrap/README.md) — 无人值守 Windows 11 入口、生命周期状态机与恢复语义
- [Windows bootstrap 扩展](docs/windows-bootstrap-extensions.zh-CN.md) — 受限外部 manifest、计划批准与受保护 UAC/Resume provenance
- [Windows RIME](windows/README.zh-CN.md) — 独立 Windows 11/PowerShell 7 x64 profile 部署与原生验收边界
- [Linux 与 WSL](docs/linux.zh-CN.md) — 仅服务器的 Ubuntu LTS/Debian 与 WSL2 安装器：组件、固定下载、登录 Shell 策略、验证
- [原生验收证据](docs/handoff-windows-rime-native-acceptance-evidence.md) — disposable Windows 11 guest 上的通过、阻塞与未验证项

## 许可证

MIT

## 联系

- GitHub: [HuberttFox/.config](https://github.com/HuberttFox/.config)
