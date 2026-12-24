# 文档

[English](README.md) | **简体中文**

dotfiles 引导仓库的技术文档。

## 索引

| 文档 | 内容 |
| --- | --- |
| [架构](architecture.zh-CN.md) | 安装流程、组件模型、事务系统、Zsh 策略、范围与忽略路径 |
| [组件](components.zh-CN.md) | 逐组件参考：formula、tap、cask、apply/verify 行为 |
| [开发](development.zh-CN.md) | 环境、验证、Bash 风格、组件编写清单 |
| [故障排查](troubleshooting.zh-CN.md) | 常见失败、报错信息与修复 |
| [密钥](secrets.zh-CN.md) | `.env` 约定、渲染器行为、安全规则 |
| [Windows bootstrap](../windows-bootstrap/README.md) | 无人值守 Windows 11 入口、生命周期状态机、恢复、manifest |
| [Windows bootstrap 软件清单](windows-bootstrap-packages.zh-CN.md) | 内建 `windows-bootstrap/packages/*.json` 逐项参考：WinGet ID、静默参数、验证方式、manual 原因 |
| [Windows bootstrap 扩展](windows-bootstrap-extensions.zh-CN.md) | 受限 `format: 2` 外部软件 manifest：provider 边界、schema、计划批准、受保护 snapshot 与模板 |
| [Windows RIME](../windows/README.zh-CN.md) | 独立 Windows 11/PowerShell 7 x64 RIME profile、恢复/report 语义、原生验收边界 |
| [Windows 验收证据](handoff-windows-rime-native-acceptance-evidence.md) | bootstrap 与 RIME 在 disposable guest 的 PASS/BLOCKED/UNVERIFIED 记录 |
| [Linux 与 WSL](linux.zh-CN.md) | 仅服务器的 Ubuntu LTS/Debian 与 WSL2 安装器：组件、固定下载、登录 Shell 策略、验证 |

## 速查

- macOS 安装器：`./install.sh`（见 [README](../README.zh-CN.md)）
- Windows bootstrap：Windows 11 x64 运行 `pwsh.exe -NoProfile -File .\windows-bootstrap\install.ps1`（Windows PowerShell 5.1 或 PowerShell 7）；`-DryRun` 不产生任何变更。根目录启动器 `bootstrap.sh`（macOS/Linux/WSL Shell 与 Windows Git Bash/MSYS2/Cygwin）、`bootstrap.cmd`（Windows cmd/资源管理器/PowerShell）与 `bootstrap.ps1`（PowerShell 5.1/7 及 macOS/Linux 上的 pwsh）会按平台路由到对应安装器。若脚本被执行策略阻止，可用 `bootstrap.cmd`、`windows-bootstrap\install.cmd`、`-ExecutionPolicy Bypass` 或 `Set-ExecutionPolicy -Scope Process Bypass`。
- Windows bootstrap 软件清单：[windows-bootstrap-packages.zh-CN.md](windows-bootstrap-packages.zh-CN.md) — 每一项内建软件的 WinGet ID、静默参数、验证方式与清理策略。
- Windows bootstrap 扩展：[windows-bootstrap-extensions.zh-CN.md](windows-bootstrap-extensions.zh-CN.md) — 受限外部 manifest、计划批准及 UAC/Resume provenance。
- Windows RIME：直接入口 `pwsh.exe -NoProfile -File .\windows\install.ps1`（Windows 11 x64）；统一 bootstrap 会在 Mint 步骤调用它。
- Linux/WSL 安装器：`./linux/install.sh`（见 [linux.zh-CN.md](linux.zh-CN.md)）— 仅服务器 Ubuntu LTS/Debian 与 WSL2 Ubuntu；支持 `--only`、`--skip`、`--no-shell-switch`、`--rollback`。
- 代理指南：[AGENTS.md](../AGENTS.md)
- macOS 沙箱测试：`./tests/integration.sh`
- Linux 沙箱测试：`./tests/linux.sh`；WSL2 验收证据见 [linux.zh-CN.md](linux.zh-CN.md)，裸机 Ubuntu/Debian 仍未认证。
- Windows 便携测试：`pwsh -NoProfile -File .\tests\windows\run.ps1`；不等于 Windows 原生验收。
