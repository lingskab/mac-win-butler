# 按需模块 3：双端实时文件桥接同步（Syncthing）

> **触发条件**：仅当用户主动提出「想在 Mac 和 Windows 之间建一个免手动拷贝、随时自动双向同步的文件夹」时才读取并执行本模块。

---

## 一、目录分层规范（避免撑爆 Mac 硬盘）

在配置前，先向用户明确「同步区」与「本地重文件区」边界：
- **共享桥接区**（`Mac ~/Bridge` ↔ `Windows C:\Bridge`）：仅放文档、截图、短素材、脚本和轻量化交付成品。
- **Windows 本地重资产区**（`C:\AIWork\` 或其他大容量目录）：大视频素材、安装包、模型权重只留 Windows 本地，**不要放进 Syncthing**。
- **代码仓库**：继续走 Git / GitHub，不放进网盘同步目录。

---

## 步骤 1：双端安装并启动 Syncthing

1. **Mac 端**：
   ```bash
   brew install syncthing
   mkdir -p ~/Bridge/{inbox,media,jobs,scripts}
   brew services start syncthing
   ```
2. **Windows 端（经 SSH 安装并建目录）**：
   ```bash
   PS_B64=$(python3 -c '
   import base64
   s = """
   [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
   New-Item -ItemType Directory -Path "C:\\Bridge\\inbox","C:\\Bridge\\media","C:\\Bridge\\jobs","C:\\Bridge\\scripts" -Force | Out-Null
   if (Get-Command winget -ErrorAction SilentlyContinue) {
     winget install --id Syncthing.Syncthing -e --accept-source-agreements --accept-package-agreements
   } else {
     Write-Output "NEED_MANUAL_INSTALL"
   }
   """
   print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
   ')
   ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
   ```
   *(若 Windows 需无界面开机后台常驻，可经用户同意创建登录时启动 Syncthing 的计划任务，并以 `--no-browser` 参数运行。)*

---

## 步骤 2：`[PAUSE FOR USER]` 网页端互相添加设备与共享目录

> 请在双端浏览器各自打开 Syncthing 本地控制台（仅监听本机回环）：
> 1. **Mac** 打开 `http://127.0.0.1:8384`，记录右上角「操作 → 显示 ID」；
> 2. **Windows** 打开 `http://127.0.0.1:8384`，点击「添加远程设备」填入 Mac 的设备 ID，并添加共享文件夹 `C:\Bridge`（勾上刚才的 Mac 设备）；
> 3. 切回 Mac 网页点击弹窗确认接受设备与共享到 `~/Bridge`；
> 两边显示「已同步 / Up to Date」后回复 **`好了`**。

---

## 步骤 3：验收双向同步

在 Mac 新建一个测试文件 `~/Bridge/inbox/sync-test.txt`，等待 3–5 秒通过 `ssh win-lan` 验证 `C:\Bridge\inbox\sync-test.txt` 已出现，验收完毕删除测试文件。
