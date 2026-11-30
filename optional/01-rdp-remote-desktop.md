# 按需模块 1：远程桌面画面控制（Windows App / RDP）

> **触发条件**：仅当用户主动提出「想直接在 Mac 窗口里看到并操作 Windows 整个桌面（例如 Windows 无外接显示器或不想切屏幕）」时才读取并执行本模块。

---

## 步骤 1：检查 Windows 系统版本与开启 RDP（仅专业版/企业版内置支持）

Windows 家庭版（Home）原生不含 RDP 服务端；执行前先只读确认版本：

```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$os = Get-CimInstance Win32_OperatingSystem
Write-Output ("Edition: " + $os.Caption)
$rdp = Get-ItemProperty -Path "HKLM:\\System\\CurrentControlSet\\Control\\Terminal Server" -Name fDenyTSConnections
Write-Output ("fDenyTSConnections (0=开启,1=关闭): " + $rdp.fDenyTSConnections)
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

- 若为专业版/企业版（Pro / Enterprise），并获用户同意开启 RDP：
  ```bash
  PS_B64=$(python3 -c '
  import base64
  s = """
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  Set-ItemProperty -Path "HKLM:\\System\\CurrentControlSet\\Control\\Terminal Server" -Name "fDenyTSConnections" -Value 0
  Set-ItemProperty -Path "HKLM:\\System\\CurrentControlSet\\Control\\Terminal Server\\WinStations\\RDP-Tcp" -Name "UserAuthentication" -Value 1
  Enable-NetFirewallRule -DisplayGroup "远程桌面" -ErrorAction SilentlyContinue
  Enable-NetFirewallRule -DisplayGroup "Remote Desktop" -ErrorAction SilentlyContinue
  # 确保仅在 Private 专用网放行 3389（收紧 Public 暴露）
  Get-NetFirewallRule -DisplayGroup "远程桌面","Remote Desktop" -ErrorAction SilentlyContinue | Set-NetFirewallRule -Profile Private
  Write-Output "已开启 Windows 远程桌面并限制仅 Private 局域网可连 (TCP 3389)"
  """
  print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
  ')
  ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
  ```
- 若为 **Windows 家庭版**：告知用户系统原生不支持 RDP 被控端，建议继续配合已配置的 Deskflow 使用，或按需自行选用开源远程桌面工具（如 RustDesk）。

---

## 步骤 2：Mac 端安装 Windows App

- 有 Homebrew：`brew install --cask windows-app`
- 无 Homebrew：打开 Mac App Store 搜索 **「Windows App」**（微软官方客户端，原 Microsoft Remote Desktop）安装。

---

## 步骤 3：`[PAUSE FOR USER]` 首次登录验收

> 请在 Mac 上打开 **Windows App**：
> 1. 点击右上角 `+` → **Add PC**；
> 2. **PC name** 填入你的 Windows 局域网 IP `<WIN_LAN_IP>`；
> 3. 添加保存后双击连接，在弹出框输入你自己的 Windows 账号密码（支持动态分辨率自适应）；
> 连接看到 Windows 桌面后回复 **`好了`**。
