# 按需模块 4：进阶桌面弹窗控制、现代工具链与代理分流

> **触发条件**：仅当用户主动提出「要用命令行自动弹窗启动 Windows 浏览器/做自动化」「要装 PowerShell 7 / Python / FFmpeg」或「想统一 Mac 与 Windows 的代理直连分流清单」时才读取本模块。

---

## 一、突破 SSH Session 0 限制：交互桌面启动器

Windows OpenSSH 会话默认跑在后台无界面的 Session 0，直接运行 `chrome.exe` 等 GUI 软件不会显示在桌面。解决思路：
1. 在 Windows 创建一条**仅在当前登录用户桌面会话运行的计划任务** `AgentDesktopLauncher`（触发条件无定时、仅手动 `schtasks /run /tn AgentDesktopLauncher` 调用），执行固定脚本 `C:\Bridge\scripts\desktop-runner.ps1`；
2. 每次需要桌面弹窗时，Agent 通过 SSH 把目标命令写入触发文件（如 `C:\Bridge\scripts\.pending-cmd.ps1`），再执行 `schtasks /run /tn AgentDesktopLauncher` 由交互桌面执行器读入、删除并运行，日志写回文件供排查。

---

## 二、隔离目录 Chrome + Playwright CDP

当需要让本地脚本安全接管已登录网站窗口时，遵守两条隔离铁律：
1. **绝不触碰日常浏览器 `Default` 目录**：每个用途单独建目录（例如 `C:\ChromeProfiles\<profile_name>`），用 `--user-data-dir` 启动隔离实例，并附加 `--disable-lcd-text` 避免 1080p 字体发红；
2. **调试端口仅绑定本地回环**：只加 `--remote-debugging-port=<port>`（默认仅监听 `127.0.0.1`），绝不监听 `0.0.0.0`。Mac 端如需调试，用 SSH 本地端口转发：`ssh -fNT -L <port>:127.0.0.1:<port> win-lan`。

---

## 三、在 Windows 补齐开发/媒体工具链的避坑要点

如用户同意安装工具链：
1. **PowerShell 7**：**不要**直接用 `winget` 装成受限 MSIX（位于 `WindowsApps` 易权限报错），建议下载官方 `PowerShell-7.x-win-x64.zip` 解压到 `C:\Program Files\PowerShell\7\`，再设为 `HKLM:\SOFTWARE\OpenSSH` 的 `DefaultShell`，并在全局 `$PSHOME\profile.ps1` 固化 UTF-8 输出编码。
2. **Python / uv / Node / FFmpeg**：安装后统一使用 `python` 或 `uv run`，**切勿在脚本里调用 `python3`**（会被系统内置微软商店别名劫持）。若有 NVIDIA 显卡，验证 `ffmpeg -encoders | findstr nvenc` 可直接启用硬件加速压制。

---

## 四、双端代理一致性分流思路（严禁泄露配置）

如果用户希望「全局代理优先，仅对指定几个国内网站/App 直连绕过」，且 Mac（如 Clash Verge）与 Windows（如 v2rayN）保持规则一致：
1. **单一数据源**：先在本地维护一份结构化 JSON 分组域名清单（按平台/服务分组，如云厂商、音视频、通讯协作等）；
2. **先备份再变更**：修改前分别备份 Mac 扩展脚本与 Windows 路由数据库（`guiNDB.db`），关闭对应软件避免退出时内存回写覆盖，将规则转为两端对应格式（Clash `DOMAIN-SUFFIX,...,DIRECT` + `MATCH`；v2rayN 新增激活一条包含分组 `domain:` 直连与兜底 `proxy` 的 `RoutingItem`，保留原 `Global` 方案一键可切回）；
3. **绝对保密**：操作和输出汇报中**严禁打印任何服务器 IP、密码、UUID、Public Key 或订阅链接**；改完后实测代表国内站点命中直连与海外对照站走代理。
