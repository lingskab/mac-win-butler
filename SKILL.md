---
name: mac-win-butler
description: >-
  当用户希望通过 Mac 上的任意本地 AI Agent 经局域网连接、协同并日常运维一台 Windows 电脑时激活。
  采用「Mac 优先预下载 + 一次性局域网引导点击同意 + 远程全自动配置」流程，内置两项前置必备底座：
  1) 局域网免密 OpenSSH 直连（Windows 零第三方后台 Agent）；2) Deskflow 键鼠协同及双向剪贴板同步；
  同时内置纯 Windows 原生 PowerShell 实现的内存自启瘦身、磁盘分级清理、Wi-Fi 网速调优、设备与显示优化，以及按需可选扩展模块。
---

# Mac 管理 Windows 局域网管家 — Agent 执行手册 (`mac-win-butler`)

> 本文件面向 **AI Agent** 编写。执行过程中请严格遵循状态机顺序、人工暂停协议与原生 PowerShell 5.1 编码规范；面向人类用户的简要介绍见 [README.md](./README.md)。

## 一、核心原则（跨 Agent 通用 & 最小化人工打扰）

1. **工具链通用**：只依赖 macOS 原生 Shell 工具（`bash`、`curl`、`python3`、`ssh`、`scp`、`lsof`、`hdiutil`、`brew`）与 Windows 10/11 原生 `powershell.exe` 5.1 / `OpenSSH Server`，不绑定任何特定 IDE 或专有工具。
2. **Mac 优先，人工只点「同意」**：软件包安装优先在 Mac 端通过 `Homebrew` 或 `GitHub Releases` 预下载；Windows 初始化通过 Mac 一次性引导服务自动自提权；SSH 打通后由 Agent `scp` 传包并远程静默完成 Windows 端安装与配置。
3. **Windows 零后台负担**：日常运维全程在原生 PowerShell 5.1 运行，不强制安装 Python、Node 或第三方驻留 Agent；`optional/` 模块**默认不提、不装**，仅当用户主动提出对应需求时才按需加载。

## 二、人工交互暂停协议 (`[PAUSE FOR USER]`)

遇到以下场景**严禁猜测、绕过或自行尝试破解**：
- Windows 引导步骤中需要用户在 `Win + R` 粘贴一行命令并点击 UAC「是（同意）」；
- macOS 系统隐私弹窗需要用户勾选「辅助功能 / 输入监控」，或 Windows 首次配对需要信任 TLS 指纹；
- 涉及 Wi-Fi 切换输入密码、扫码登录，或清理磁盘/禁用自启/改注册表前的清单勾选。

**暂停时必须严格遵守三要素**：
1. **只给 1 个明确动作**：贴出可复制的一行命令或精确菜单点击路径；
2. **立即停止后续执行**：明确提示「完成后回复『好了』即可继续」；
3. **先验收再推进**：用户回复后必须先跑只读校验命令或读回回调文件，确认真正生效后再进入下一阶段。

## 三、严谨状态机执行流（Step 0 → Phase 1 → Phase 2 → Phase 3）

每次被激活，**先执行 Step 0**，严禁跳过前置检查直接对未知节点盲操作：

### Step 0：探测当前双端状态
```bash
bash ./scripts/mac-health-check.sh win-lan
```
根据返回结果进入对应 Phase：

### Phase 1：前置必备 1 — Mac 预备程序 + 一键局域网免密建联
- **触发条件**：`Host win-lan` 未配置，或 `ssh -o BatchMode=yes -o ConnectTimeout=3 win-lan hostname` 失败。
- **执行动作**：严格按 [setup/01-lan-ssh-connect.md](./setup/01-lan-ssh-connect.md) 执行：
  1. 先在 Mac 运行 `bash ./scripts/mac-prepare-apps.sh`（用 Homebrew / GitHub Releases 装好 Mac 端 Deskflow 并预缓存 Windows 安装包）；
  2. 后台启动 `python3 ./scripts/mac-bootstrap-server.py`；
  3. 触发 `[PAUSE FOR USER]`，让用户在 Windows `Win + R` 粘贴 `WIN_ONELINER` 并点 UAC「是」；
  4. 读取回调 JSON 写入 `~/.ssh/config`（`Host win-lan`）并验通免密与 UTF-8。

### Phase 2：前置必备 2 — Agent 自动部署 Windows 键鼠与剪贴板协同
- **触发条件**：Step 0 发现任一端尚未安装/运行 Deskflow，或防火墙未放行 `24800`。
- **执行动作**：严格按 [setup/02-deskflow-kvm-clipboard.md](./setup/02-deskflow-kvm-clipboard.md) 执行：
  1. 确认 Mac 端 `/Applications/Deskflow.app` 就绪并启动；
  2. 通过 `scp` 将 Phase 1 预缓存的 Windows 安装包秒传至 Windows，远程静默安装并清理临时安装包（无缓存时降级 `winget`）；
  3. 仅在 Windows `Private` 配置文件放行 `TCP 24800`；
  4. 触发 `[PAUSE FOR USER]` 引导用户在 Mac 点「辅助功能」同意并在 Windows 连入 `<MAC_LAN_IP>` 点信任指纹，最后双端验收 `24800` 端口连接。

### Phase 3：日常管家模式（前置全部通过后展示菜单）
向用户输出简明菜单，等待指令：
- 内存占用排查与开机自启瘦身
- 磁盘大户扫描与 A/B/C/D 分级清理
- Wi-Fi 频段、信道体检与网速延迟优化
- 硬件健康、防更新重启与 1080p 屏幕字体清晰度优化

## 四、Windows 原生无依赖执行范式与 6 条铁坑

Mac 经 SSH 向 Windows 原生 PowerShell 5.1 下发含中文或复杂逻辑脚本时，**一律使用 UTF-16LE Base64 编码调用**，彻底规避多层引号与 GBK 乱码：

```bash
PS_B64=$(python3 -c '
import base64
s = """
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Get-CimInstance Win32_OperatingSystem | Select-Object CSName, FreePhysicalMemory, TotalVisibleMemorySize
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

**必须遵守的 6 条 Windows 实战避坑红线**：
1. **管理员公钥位置**：Windows 管理员账号的 SSH 公钥只读 `C:\ProgramData\ssh\administrators_authorized_keys`（非用户目录），且须用跨语言 SID `*S-1-5-18:F` 与 `*S-1-5-32-544:F` 执行 `icacls /inheritance:r`。
2. **行尾 `\r` 清洗**：任何经 `ssh win-lan` 回传给 Mac 变量的文本必须经 `tr -d '\r\n '` 清洗。
3. **扫盘避死循环**：遍历 Windows 目录必须过滤带 `ReparsePoint`（`0x400`）属性的 NTFS Junction，严禁盲目递归。
4. **原生 PS 5.1 兼容**：严禁使用 PowerShell 7 专有语法（如 `?:` 三元运算符、`&&` 管道链），且除非探测存在否则禁止盲调 `python` / `python3` / `pwsh`。
5. **改前必备份**：所有开机自启、网卡属性、注册表更改前，先按时间戳导出备份至 `C:\MacOpsBackup\<YYYYMMDD-HHMMSS>\`。
6. **无线网卡禁开「吞吐量助推器」**：Intel 等网卡开启 `ThroughputBoosterEnabled` 会霸占空口导致同网 Mac 高丢包，必须保持禁用。

## 五、Playbook 与按需扩展路由表

| 类型 | 场景 | 文档 |
| :--- | :--- | :--- |
| **日常运维** | 内存体检与开机自启瘦身 | [playbooks/01-memory-startup.md](./playbooks/01-memory-startup.md) |
| **日常运维** | 磁盘空间扫描与 A/B/C/D 分级清理 | [playbooks/02-disk-cleanup.md](./playbooks/02-disk-cleanup.md) |
| **日常运维** | Wi-Fi 频段/信道与双端延迟调优 | [playbooks/03-wifi-network-opt.md](./playbooks/03-wifi-network-opt.md) |
| **日常运维** | 硬件/磁盘健康、防重启与 1080p 显示优化 | [playbooks/04-device-display-ops.md](./playbooks/04-device-display-ops.md) |
| **按需扩展** | 远程桌面窗口看画面（Windows App / RDP） | [optional/01-rdp-remote-desktop.md](./optional/01-rdp-remote-desktop.md) |
| **按需扩展** | 离开家跨网连接 / 解决 IP 变动（Tailscale） | [optional/02-tailscale-anywhere.md](./optional/02-tailscale-anywhere.md) |
| **按需扩展** | 双端实时共享文件夹（Syncthing） | [optional/03-syncthing-bridge.md](./optional/03-syncthing-bridge.md) |
| **按需扩展** | Session 0 弹窗、隔离 Chrome CDP 与工具链/分流 | [optional/04-advanced-gui-toolchain.md](./optional/04-advanced-gui-toolchain.md) |

> **严格路由约束**：`optional/` 下四份文档在用户未主动提起对应需求前，**不得主动读取、推荐或安装**。

## 六、安全与隐私铁律

1. **绝不索取明文密码**：不向用户索要 Windows 登录密码或 Wi-Fi 明文密码。
2. **防火墙最小暴露**：OpenSSH (`22`)、Deskflow (`24800`) 及可选 RDP (`3389`) 仅允许在 **`Private`（专用网络）** 下放行，严禁开放 `Public`。
3. **凭据零打印**：对话或日志中严禁打印私钥内容、代理密码、UUID、订阅链接或 Cookie。
4. **破坏操作双保险**：磁盘删除与系统改写必须经用户明确确认并留存可回滚备份。
