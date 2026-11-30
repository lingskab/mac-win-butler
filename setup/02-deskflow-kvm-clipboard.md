# 前置必备 2：由 Mac Agent 全自动部署 Windows 键鼠与剪贴板协同

目标：趁上一步 SSH 已打通且 Mac 已预备好程序包，由 **Mac Agent 自动把安装包传给 Windows 并完成静默安装与防火墙配置**，最后只让用户「点同意」授权辅助功能与信任配对，完成鼠标跨屏与双向剪贴板同步。

默认拓扑：**Mac 作为主控端（Server，插着主要键鼠）**，**Windows 作为受控端（Client）**。

---

## 步骤 1：确认 Mac 安装包就绪 & 获取局域网 IP

```bash
MAC_LAN_IP=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)
echo "Mac 局域网 IP: ${MAC_LAN_IP:-未检测到}"

if [ ! -d "/Applications/Deskflow.app" ]; then
  bash ./scripts/mac-prepare-apps.sh
fi
WIN_INSTALLER=$(ls -t "$HOME/.cache/mac-win-butler"/deskflow*.msi "$HOME/.cache/mac-win-butler"/Deskflow*.msi "$HOME/.cache/mac-win-butler"/deskflow*.exe "$HOME/.cache/mac-win-butler"/Deskflow*.exe 2>/dev/null | head -n 1 || true)
echo "Mac 预缓存的 Win 安装包: ${WIN_INSTALLER:-无（将尝试 Windows winget）}"
```

---

## 步骤 2：Windows 端全自动安装 Deskflow + 仅 `Private` 放行 `TCP 24800`

### 2.1 先在 Windows 检查是否已安装 + 自动放行专用网防火墙
```bash
PS_B64=$(python3 -c '
import base64
s = """
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$rule = Get-NetFirewallRule -Name "MacButler-Deskflow-Private-In" -ErrorAction SilentlyContinue
if (-not $rule) {
    New-NetFirewallRule -Name "MacButler-Deskflow-Private-In" -DisplayName "MacButler Deskflow (Private LAN)" -Enabled True -Direction Inbound -Protocol TCP -LocalPort 24800 -Profile Private -Action Allow | Out-Null
    Write-Output "已添加专用网防火墙规则 TCP 24800"
} else {
    Set-NetFirewallRule -Name "MacButler-Deskflow-Private-In" -Profile Private -Enabled True | Out-Null
    Write-Output "专用网防火墙规则 TCP 24800 已就绪"
}
$df = @("$env:ProgramFiles\\Deskflow\\deskflow.exe", "$env:LOCALAPPDATA\\Programs\\Deskflow\\deskflow.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($df) {
    Write-Output ("WIN_DESKFLOW_INSTALLED=" + $df)
} else {
    Write-Output "WIN_DESKFLOW_INSTALLED=false"
}
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

### 2.2 若未安装，优先 `scp` 秒传 Mac 预缓存包并远程静默安装
- 若 `WIN_INSTALLER` 存在（优先用 Mac 下载好的缓存，比在 Windows 现拉快且不受国内网络/代理限制）：
  ```bash
  REMOTE_NAME=$(basename "$WIN_INSTALLER")
  scp -o BatchMode=yes "$WIN_INSTALLER" "win-lan:C:/Windows/Temp/${REMOTE_NAME}"
  ```
  根据安装包后缀远程静默安装并自动清理临时文件：
  ```bash
  PS_B64=$(python3 - "$REMOTE_NAME" << 'PY'
import base64, sys
fname = sys.argv[1]
if fname.lower().endswith(".msi"):
    install_cmd = f'$p = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i", $pkg, "/qn", "/norestart" -Wait -PassThru'
else:
    install_cmd = f'$p = Start-Process -FilePath $pkg -ArgumentList "/S" -Wait -PassThru'

s = f"""
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$pkg = "C:\\Windows\\Temp\\{fname}"
{install_cmd}
Remove-Item -Path $pkg -Force -ErrorAction SilentlyContinue
Write-Output ("InstallExitCode=" + $p.ExitCode)
$df = @("$env:ProgramFiles\\Deskflow\\deskflow.exe", "$env:LOCALAPPDATA\\Programs\\Deskflow\\deskflow.exe") | Where-Object {{ Test-Path $_ }} | Select-Object -First 1
Write-Output ("InstalledPath=" + ($(if ($df) {{ $df }} else {{ "NOT_FOUND" }})))
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
PY
)
  ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
  ```
- 若 Mac 未命中缓存且 `winget` 可用，再由 Windows 尝试 `winget install --id Deskflow.Deskflow -e --accept-source-agreements --accept-package-agreements --silent`；两者均不可用才提示 `[PAUSE FOR USER]` 手动安装。

---

## 步骤 3：打开 Mac 端 Deskflow 并触发 `[PAUSE FOR USER]` 极简点同意配对

在 Mac 端启动 Deskflow：
```bash
open -a Deskflow
```

询问用户桌面摆放方向（Windows 在 Mac 屏幕的左 / 右 / 上 / 下方），停下来只让用户点必须由人工同意的系统隐私授权与首次指纹确认：

### `[PAUSE FOR USER]` 暂停引导模板

> 双端 Deskflow 都已由我自动安装完毕并放行好局域网端口。接下来只需你在屏幕前做最后两步授权与配对（你的 Mac 局域网 IP 是 **`<MAC_LAN_IP>`**）：
>
> **1. 在 Mac 上点同意：**
> - 若弹出权限请求，前往 **系统设置 → 隐私与安全性 → 辅助功能**（及如有提示的「输入监控」），开启 **Deskflow** 开关；
> - 在 Deskflow 主界面选 **Server（主控端）**，把 Windows 屏幕图标拖到桌面上实际对应的一侧，确认开启 **剪贴板共享** 后点 **Start**。
>
> **2. 在 Windows 上打开并点信任：**
> - 从开始菜单打开 **Deskflow**，选择 **Client（受控端）**；
> - 填入 Server 地址 **`<MAC_LAN_IP>`** 点击连接，首次弹出 TLS 安全指纹提示时点 **信任 / Accept**（建议顺手勾选开机自启）。
>
> 完成后试试鼠标能不能直接从 Mac 滑进 Windows，并回复 **`好了`**。

---

## 步骤 4：端到端验收

收到用户回复后，分别核查 Mac `TCP 24800` 监听与 Windows Deskflow 连接状态：

```bash
echo "=== Mac Server 24800 端口监听 ==="
lsof -nP -iTCP:24800 -sTCP:LISTEN || echo "[WARN] 未检测到 24800 监听，请检查 Mac Deskflow 是否已 Start"

echo "=== Windows Deskflow 进程与 TCP 24800 会话 ==="
PS_B64=$(python3 -c '
import base64
s = """
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$proc = Get-Process -Name "*deskflow*" -ErrorAction SilentlyContinue | Select-Object Name, Id
if ($proc) { $proc | Format-Table -AutoSize } else { Write-Output "未运行 Deskflow" }
$conn = Get-NetTCPConnection -RemotePort 24800 -State Established -ErrorAction SilentlyContinue | Select-Object LocalAddress, LocalPort, RemoteAddress, RemotePort, State
if ($conn) { $conn | Format-Table -AutoSize } else { Write-Output "未检测到 ESTABLISHED 24800 连接" }
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

最后请用户在 Mac 复制一段文字并滑鼠移至 Windows 粘贴验证，通过后正式展示日常运维菜单！
