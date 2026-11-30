# Mac-Win Butler（Mac 管理 Windows 局域网管家）

让 **Mac 上的任意本地 AI Agent**（Antigravity、Claude Code、Cursor、Codex 等）通过局域网成为你 Windows 电脑的系统管家。

**核心理念：Windows 零后台负担、安装配置全自动、人只需要在弹窗时点「同意」。**
不需要在 Windows 上装 AI Agent、不需要配代理环境，也不需要手动写一大堆复杂脚本。

---

## 工作流程有多简单？

```text
  Mac 端（Agent 全包）                     Windows 端（极简配合）
  ─────────────────────                     ──────────────────────
  1. 用 Homebrew/GitHub 自动装好             2. 按 Win+R 粘贴 1 行短命令
     Mac 程序 + 预下好 Win 安装包               弹出权限窗时点一下「是(同意)」
          │                                            │
          └──────► 3. 自动开启 OpenSSH 并把 IP 发回 Mac ◄┘
                             │
          ┌──────────────────▼──────────────────┐
          │  4. Mac Agent 自动把安装包传过去静默装好 │
          │     你只需点一下允许辅助功能/信任配对      │
          └──────────────────┬──────────────────┘
                             ▼
          5. 通了！以后动动嘴就能帮 Windows：
             清内存 · 清 C 盘 · 调 Wi-Fi · 治字体发虚
```

---

## 包含哪些能力？

### 1. 两大前置必备底座（开局自动带你配通）
- **局域网免密直连（Windows 原生 OpenSSH）**：纯系统自带组件，仅在家庭/专用局域网放行，配完后 Mac 端随时无感执行排查与运维，不索取你的 Windows 密码。
- **键鼠协同 + 双向剪贴板（Deskflow）**：Mac 一套键盘鼠标可以直接滑进 Windows 屏幕边界控制电脑，两边复制粘贴文本/命令瞬间同步。

### 2. 四大开箱即用管家能力（Windows 零额外依赖）
- **内存与开机自启瘦身**：盘点高内存进程与隐藏自启项，先全量备份，再给建议清单等你勾选后安全禁用。
- **磁盘空间分级清理**：快速扫出占用大户，严格按 `A(系统缓存) / B(软件缓存) / C(大文件逐项问) / D(个人资料严禁碰)` 执行，绝不误删聊天记录和照片。
- **Wi-Fi 与网速延迟优化**：抓出误连 2.4GHz、信道拥堵和网卡节能问题，给出前后实测对比表（内置避坑：绝不乱开抢占空口导致 Mac 丢包的参数）。
- **设备健康与 1080p 显示优化**：巡检硬盘健康与系统报错、防夜间自动更新重启、修复 1080p 显示器小字发虚/边缘发红。

### 3. 按需可选扩展（你不提，它不装）
需要时直接告诉 Agent，就会按需启用：
- **远程桌面看画面**（Windows App / RDP）
- **出门在外跨网控制 & 固定 IP**（Tailscale）
- **双端文件夹实时自动同步**（Syncthing）
- **进阶桌面弹窗控制 / 现代工具链 / 代理分流思路**

---

## 如何安装并使用？（支持任意 Mac Agent）

### 方式一：Git 克隆（推荐，方便以后一行 `git pull` 更新）

选择你正在使用的 Mac Agent 对应命令执行一次即可：

```bash
# 1. Antigravity 用户
git clone https://github.com/lingskab/mac-win-butler.git ~/.gemini/config/skills/mac-win-butler

# 2. Claude Code 用户
git clone https://github.com/lingskab/mac-win-butler.git ~/.claude/skills/mac-win-butler

# 3. 通用 .agents 生态 / Codex / Cursor 等
git clone https://github.com/lingskab/mac-win-butler.git ~/.agents/skills/mac-win-butler
```

> 后续需要更新版本时，进入对应目录执行 `git pull` 即可；如果你有多个 Agent，也可以先 `git clone` 到统一目录再 `ln -s` 软链过去。

### 方式二：直接发 ZIP 压缩包给朋友
在 GitHub 页面点击 **Code → Download ZIP**（或直接分享打包好的 `mac-win-butler.zip`），解压后放入上述任意一个 Agent 的 skills 目录即可。

---

## 怎么开始第一句话？

装好后，直接对你的 Mac Agent 说：

- **首次接新电脑**：
  > 「用 `mac-win-butler` 帮我把 Mac 和家里的 Windows 连起来，并把键鼠协同配好。」
- **连好后日常体检清理**：
  > 「用 `mac-win-butler` 帮我看看 Windows 的内存和 C 盘空间，顺便测下 Wi-Fi 慢不慢。」
- **解决屏幕字虚问题**：
  > 「Windows 外接 1080p 显示器看网页小字发虚，帮我按 `mac-win-butler` 优化一下。」

**遇到需要你点一下的地方怎么办？**
当需要 Windows UAC 弹窗点「是」、Mac 系统设置勾选「辅助功能」、或确认清理哪几项时，Agent 会自动停下来只告诉你**那一步具体怎么点**；做完后回复一句 **`好了`**（或选好的编号），Agent 会自动验收并继续往下执行。

---

## 安全与隐私保障

- **绝不索取明文密码**：SSH 只走本地生成的 `ed25519` 公钥免密认证。
- **仅限家庭/专用局域网**：防火墙规则只对 `Private` 网络放行，绝不暴露 `Public` 公网端口。
- **改前必备份，可一键回滚**：所有开机自启、网卡属性、注册表修改都会先按时间戳导出备份至 `C:\MacOpsBackup\`。

---

## 仓库结构

```text
mac-win-butler/
├── SKILL.md                           # 给 AI Agent 看的严格执行规范与状态机
├── README.md                          # 给人类用户看的快速上手说明（本文件）
├── scripts/                           # Mac 预下载脚本、一次性引导 HTTP 服务、Windows 初始化与健康体检脚本
├── setup/                             # 两大前置必备流程手册（局域网建联 + 键鼠协同）
├── playbooks/                         # 四份零依赖日常运维手册（内存/磁盘/Wi-Fi/设备与显示）
└── optional/                          # 四份按需扩展模块（RDP/Tailscale/Syncthing/进阶工具链）
```
