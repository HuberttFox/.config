# Linux 与 WSL 服务器配置

[English](linux.md) | **简体中文**

[`linux/install.sh`](../linux/) 管理 Ubuntu LTS / Debian 服务器与 WSL2 Ubuntu LTS。仅面向服务器：不包含桌面环境、GUI 应用、输入法、字体或 WSLg 软件包。macOS 安装器（`install.sh`）与 Windows 入口（`windows-bootstrap/`、`windows/`）保持独立，不经过本脚本。

## 快速开始

```bash
# 根目录启动器：检测 Linux/WSL 后执行本安装器（参数相同）
./bootstrap.sh

# 安装全部组件（服务器 Shell 环境、开发 CLI、cc-switch CLI、AI 编码 CLI）
./linux/install.sh

# 指定组件
./linux/install.sh --only git,zsh,zim,tmux,fzf,starship,cc-switch-cli,gh,yazi,vim,lazygit,codex,claude-code,opencode,pi,oh-my-pi

# 列出组件
./linux/install.sh --list

# 自动化安全模式：绝不询问或更改登录 Shell
./linux/install.sh --no-shell-switch

# 回滚最近一次安装
./linux/install.sh --rollback latest
```

请以普通用户（非 root）运行；apt 软件包通过 `sudo apt-get` 安装。流程为 `安装 apt 软件包 → 应用配置 → 验证`，文件、符号链接与安装的二进制均按与 macOS 安装器相同的事务布局记录（`~/.local/state/dotfiles-installer/runs/<run-id>`）。

## 组件

| 组件 | apt 软件包 | 安装产物 / 动作 | 验证方式 |
| --- | --- | --- | --- |
| `git` | `git` | 仓库共享 git 配置 | 仓库文件存在、`git` 在 PATH |
| `zsh` | `zsh` | 受管的 `~/.zshenv` / `~/.zshrc` loader，指向 `~/.config/zsh/*` | `zsh` 在 PATH 且两个 loader 存在 |
| `zim` | — | `~/.zimrc` 符号链接、zimfw 引导到 `~/.zim` | `~/.zim/zimfw.zsh`、`~/.zim/init.zsh`、`~/.zimrc` 为符号链接 |
| `tmux` | `tmux` | TPM 克隆到 `~/.tmux/plugins/tpm` 并安装插件 | TPM 文件存在且 `tmux` 能加载 `tmux/tmux.conf` |
| `fzf` | — | 固定版本 `v0.76.0` 二进制 → `~/.local/bin/fzf` | `fzf --version`、`fzf --zsh` |
| `starship` | — | 固定版本 `v1.28.1` musl 二进制 → `~/.local/bin/starship` | `starship --version` |
| `cc-switch-cli` | — | 固定版本 `v5.13.0` musl 二进制 → `~/.local/bin/cc-switch` | `cc-switch --version` |
| `gh` | — | 固定版本 `v2.108.0` 二进制 → `~/.local/bin/gh` | `gh --version` |
| `yazi` | — | 固定版本 `v26.9.1` Debian 包经 `dpkg-deb` 提取 → `~/.local/bin/yazi` 与 `~/.local/bin/ya` | `yazi --version`、`ya --version` |
| `vim` | `vim` | apt 软件包 | `vim` 在 PATH |
| `lazygit` | — | 固定版本 `v0.68.0` 二进制 → `~/.local/bin/lazygit` | `lazygit --version` |
| `codex` | — | 固定版本 `v0.180.0` musl 二进制 → `~/.local/bin/codex` | `codex --version` |
| `claude-code` | — | 固定版本 `v2.1.358` 二进制 → `~/.local/bin/claude` | `claude --version` |
| `opencode` | — | 固定版本 `v2.6.7` 二进制 → `~/.local/bin/opencode` | `opencode --version` |
| `pi` | — | 固定版本 `v1.11.0` 应用归档 → `~/.local/share/pi`，启动器符号链接 `~/.local/bin/pi` | `pi --version`、应用资源存在 |
| `oh-my-pi` | — | 固定版本 `v19.8.14` 二进制 → `~/.local/bin/omp` | `omp --version` |

Ubuntu 24.04 自带 fzf 0.44，早于 `fzf --zsh`（需要 >= 0.48）；仓库的 `zsh/fzf.zsh` 依赖该参数，因此 fzf 从固定的 GitHub release 安装而不是 apt。

AI 编码 CLI 使用固定版本的 GitHub release。认证、provider 配置与运行时状态仍由用户管理；安装器不写入任何 agent 配置或凭据。

`yazi` 以 Debian 软件包资产发布；安装器使用随 apt 提供的 `dpkg-deb` 提取，并将 `yazi` 与其 `ya` 配套 CLI 安装到 `~/.local/bin`。

## 固定版本下载

每个下载在安装前都会校验内嵌 SHA-256；x86_64 与 aarch64 资产均固定。二进制归档与 yazi 的 Debian 软件包均提取并安装到 `~/.local/bin`；Pi 归档解包为完整 `pi/` 应用目录放到 `~/.local/share/pi`，并创建启动器符号链接。

| 组件 | Release | 归档 | SHA-256 |
| --- | --- | --- | --- |
| `fzf` | `v0.76.0`（`junegunn/fzf`） | `fzf-0.76.0-linux_amd64.tar.gz` / `-linux_arm64.tar.gz` | `7eb7b8db41cd3d996979cc816e79221613aa841ab895943b4156fca44177d4a5` / `1c392676742a34bbadbfd8d8b5223836016a6da9afdc35e6785e32d57d5e85b4` |
| `starship` | `v1.28.1`（`starship/starship`） | `starship-x86_64-unknown-linux-musl.tar.gz` / `starship-aarch64-unknown-linux-musl.tar.gz` | `e37c84a07c3ed34da273934c2474380ddac1f1c67a6593051e8a938b04e3e168` / `d75976c3c9dc52da148657e7615ac04f7aa93ae0c87e5c67cd938e252812bdb4` |
| `cc-switch-cli` | `v5.13.0`（`SaladDay/cc-switch-cli`） | `cc-switch-cli-linux-x64-musl.tar.gz` / `-arm64-musl.tar.gz` | `ab7445fd71fff0f61a52356e87f198d5f1aaab6da6dd28eaf9cc7f68118bcf71` / `56ba6479c66078685d1cb23ac10c71fe44141c02cf84083fb0d0bd1ab5079e35` |
| `gh` | `v2.108.0`（`cli/cli`） | `gh_2.108.0_linux_amd64.tar.gz` / `gh_2.108.0_linux_arm64.tar.gz` | `09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e` / `46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02` |
| `yazi` | `v26.9.1`（`sxyazi/yazi`） | `yazi-x86_64-unknown-linux-gnu.deb` / `yazi-aarch64-unknown-linux-gnu.deb` | `331d6247c0a0fd549f14cd599a928a529b8b22eded1bb1f61a518376c7621b45` / `0384a3b7c28ad6aa05ac1bb434dd4e7594051b6be4a1b07d43ca19a86826a315` |
| `lazygit` | `v0.68.0`（`jesseduffield/lazygit`） | `lazygit_0.68.0_linux_x86_64.tar.gz` / `lazygit_0.68.0_linux_arm64.tar.gz` | `a6d8b2b1e193f5a51cd69d7f33009d38842e57740a38099deb0a2865cd7c58a4` / `13b33efd07da18bb72728c794aafbcd5a5f6dd21ad427a235e4edf161660ccce` |
| `codex` | `rust-v0.180.0`（`openai/codex`） | `codex-x86_64-unknown-linux-musl.tar.gz` / `codex-aarch64-unknown-linux-musl.tar.gz` | `5e71d014a798f154f0bf569f7b3b580b6506ddc3981fadbe8c7947c9bb8ea008` / `4ed8e88d543f90fb5d695303f739f3ec50a515cf1d8cf04f6c24e3d5c9b7409c` |
| `claude-code` | `v2.1.358`（`anthropics/claude-code`） | `claude-linux-x64.tar.gz` / `claude-linux-arm64.tar.gz` | `cbf003942505c24e9974011e5b06e8228db7fda790ec46d0853a9ddddd59a476` / `8c9d329420ad10ea5086dabec1edccaa18233c9fdcc76b61c575c499fcc23f97` |
| `opencode` | `v2.6.7`（`anomalyco/opencode`） | `opencode-linux-x64.tar.gz` / `opencode-linux-arm64.tar.gz` | `528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217` / `0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184` |
| `pi` | `v1.11.0`（`earendil-works/pi`） | `pi-linux-x64.tar.gz` / `pi-linux-arm64.tar.gz` | `347e2f9f2a33eca08b60587e227ea9262772bf1f344708a9b7fc31f7d2bcb6ba` / `d13dfb0ea87bbac2b740b7a290e44aeded314aef8376a709cb01254528186ca9` |
| `oh-my-pi` | `v19.8.14`（`can1357/oh-my-pi`） | `omp-linux-x64` / `omp-linux-arm64` | `91383cac9bee60ff5c4c8434a4121766828c4b1e2639c5ef4e0a85637c6a725a` / `443d295404a20375635343310c8d74aa1edb95f807e10b70ff26416da48a2432` |

## cc-switch CLI

上游 `farion1231/cc-switch` 是桌面 GUI 应用；Linux 服务器使用社区 CLI fork [`SaladDay/cc-switch-cli`](https://github.com/SaladDay/cc-switch-cli)（MIT、Rust，二进制名 `cc-switch`）。它负责切换 Claude Code、Codex、Gemini CLI、OpenCode 与 Pi 的 provider 配置。数据与凭据位于 `~/.cc-switch/`（SQLite + skills），不进入仓库、不提交。补全：`cc-switch completions install --activate`。

macOS 的 `ccswitch` 组件安装的是上游 GUI cask，与 Linux CLI 组件不是同一个产品。

## 登录 Shell

当选中 `zsh` 组件且当前登录 Shell 不是 zsh 时：

- 交互式运行会先询问，再执行 `chsh -s <zsh>`
- `--switch-shell` 不询问直接执行 `chsh -s <zsh>`
- `--no-shell-switch` 与非交互运行绝不更改登录 Shell
- `--configure-zsh` 只写入 zsh loader，不切换

`chsh` 可能要求输入密码；当前会话不会被替换。

## WSL 说明

WSL2 Ubuntu 按 Linux 服务器处理。安装器会检测 WSL，但目前不写入任何 Windows 互操作配置。建议在安装器之外手动设置：

- `/etc/wsl.conf`：`[boot]` 下 `systemd=true`；可考虑 `[interop]` 下 `appendWindowsPath=false`，避免 Windows PATH（git/python/node）混入 Shell，只暴露需要的包装命令
- 仓库与 dotfiles 放在 Linux 文件系统（`~/`），不要放 `/mnt/c` 或 `/mnt/d`（性能、权限、CRLF）
- tmux 剪贴板脚本在 macOS 用 `pbcopy`，Linux 桌面用 `wl-copy`/`xclip`，WSL 用 `clip.exe`/`powershell.exe`；没有可用的剪贴板工具时 copy-mode 仍保留 tmux buffer

## 验证

`./tests/linux.sh` 在临时 HOME 中运行，使用 stub 化 `apt-get`、`sudo`、`chsh`、`getent`、`zsh`、`git`、`curl`、`wget` 与 `tmux`，绝不真正调用 apt、sudo、网络或 `chsh`。覆盖：组件选择、非 Linux 与不支持发行版的拒绝、apt 调用、受管 loader 写入、回滚、zim/tmux 引导、固定二进制下载（含归档重命名、应用目录安装、裸二进制安装、Debian 包提取与校验和不匹配失败）以及登录 Shell 切换。

沙箱测试不认证真机上的实际安装，请在目标主机单独验证。

### WSL2 验收记录（2026-12-24）

使用官方镜像新建一次性实例（`wsl --install -d Ubuntu-24.04 --no-launch --web-download`；WSL 2.7.12、Ubuntu 24.04.5 LTS、内核 `6.18.33.2-microsoft-standard-WSL2`），创建非 root 用户 `tester`，将 `c3c34a1` 提交的仓库复制到其 `~/.config`。执行 `./linux/install.sh --no-shell-switch` 全部阶段通过：

- apt 安装 `git`、`zsh`、`tmux`
- `zim` 克隆 13 个配置模块并生成 `~/.zim/init.zsh`
- `tmux` 克隆 TPM 并安装插件；`verify` 在临时 server 中加载 `tmux/tmux.conf`
- `fzf` 0.76.0、`starship` 1.28.1、`cc-switch` 5.13.0 下载、SHA-256 校验并安装到 `~/.local/bin`
- `zsh -ic` 加载受管 loader，`fzf --zsh` 与 `starship init zsh` 均正常；首次启动有一条既有的 zim completion 顺序警告（不影响使用）
- 第二次运行识别已安装二进制并幂等完成
- `--rollback <first-run-id>` 移除了受管 loader、`~/.local/bin` 二进制、`~/.zimrc` 符号链接与 TPM 目录

测试结束后已注销一次性发行版（`wsl --unregister Ubuntu-24.04`）。该记录只认证本次测试的 WSL2 路径；裸机 Ubuntu/Debian 仍未验证。

AI CLI 组件（`codex`、`claude-code`、`opencode`、`pi`、`oh-my-pi`）以及之后新增的 `gh`、`yazi`、`vim`、`lazygit` 是在本次验收之后加入的，仅由沙箱测试覆盖；目前尚无它们的实机 WSL2 或裸机验收记录。
