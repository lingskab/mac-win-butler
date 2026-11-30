# 日常运维 4：硬件健康、防自动重启与 1080p 显示清晰度优化

全程基于 Windows 原生 PowerShell 5.1 实现。**核心铁律**：只读巡检随时做，修改电源、更新策略或字体平滑注册表前必须先备份并获用户确认。

---

## 步骤 1：硬件状态、磁盘健康与近期错误日志巡检（只读）

```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output "=== CPU / 内存 / 系统信息 ==="
$cs = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Write-Output ("型号: $($cs.Manufacturer) $($cs.Model) | CPU: $($cpu.Name) | 内存: $([math]::Round($cs.TotalPhysicalMemory/1GB,1)) GB")

Write-Output "`n=== 显卡与驱动信息 ==="
Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion, CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate | Format-Table -AutoSize

Write-Output "=== 物理磁盘健康与可靠性 ==="
Get-PhysicalDisk | Select-Object FriendlyName, MediaType, HealthStatus, OperationalStatus, @{N="Size_GB";E={[math]::Round($_.Size/1GB,1)}} | Format-Table -AutoSize

Write-Output "=== 最近 15 条系统错误/严重事件（System Error/Critical） ==="
Get-WinEvent -FilterHashtable @{LogName="System"; Level=1,2} -MaxEvents 15 -ErrorAction SilentlyContinue |
  Select-Object TimeCreated, Id, ProviderName, @{N="Msg";E={($_.Message -replace "\\s+"," ").Substring(0,[math]::Min(90,$_.Message.Length))}} |
  Format-Table -AutoSize -Wrap
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

---

## 步骤 2：按需系统稳定优化（防休眠断联 & 防半夜更新重启）

先查当前电源计划与 Windows Update 策略；如用户同意加固再备份原注册表并设置：

- **电源防断联（针对台式机或需远程唤醒/长时间保持连接的主机）**：
  - 可用 `powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c`（或读取 `powercfg /list` 选「高性能/平衡」），并设接通电源永不休眠：`powercfg /change standby-timeout-ac 0`。
- **防止 Windows Update 工作/夜间擅自重启（需先备份）**：
  - 备份键值至 `C:\MacOpsBackup\update-<timestamp>\`，然后按用户确认写入 `HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU`：
    - `NoAutoRebootWithLoggedOnUsers = 1`
    - `AUOptions = 3`（仅自动下载，重启由人点）

### `[PAUSE FOR USER]` 确认模板
列出拟改动的电源与更新策略（特别是笔记本用户通常不希望关闭合盖休眠，需明确问清是否要禁用休眠），用户回复同意后再执行并附一键还原命令。

---

## 步骤 3：1080p 显示器小字发虚 / 边缘发红专项优化（按需启用）

**适用症状**：用户反馈「1080p 屏幕上看网页/文档的小字发虚，或者字体边缘泛红泛蓝，不如 Mac 清晰」。
**原理**：Windows ClearType 默认采用 RGB 次像素彩色抗锯齿，在低 PPI（如 24~27 寸 1080p）或非标准子像素排列面板上容易出现彩边与发虚。

### 3.1 检查当前字体平滑与浏览器状态（只读）
```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Get-ItemProperty -Path "HKCU:\\Control Panel\\Desktop" |
  Select-Object FontSmoothing, FontSmoothingType, FontSmoothingGamma, FontSmoothingOrientation | Format-List
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```
*(其中 `FontSmoothingType = 2` 为 ClearType 彩边渲染，`1` 为纯灰度抗锯齿。)*

### 3.2 `[PAUSE FOR USER]` 选择优化方案
向用户说明可选两级方案：
1. **方案 A（推荐优先）**：将系统全局字体平滑从 `ClearType (2)` 切换为**纯灰度平滑 (`1`)**，同时为 Chrome / Edge 快捷方式附加 `--disable-lcd-text` 参数以消除网页小字红边；
2. **方案 B（极致接近 Mac 观感，可选）**：在方案 A 基础上，允许用户将 Mac 常用中英文字体（如开源的 Noto Sans/Serif CJK、Space Mono 等）按需同步安装到 Windows。

### 3.3 执行方案 A（先导出 `.reg` 备份再修改，需注销或重启生效）
```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$bakDir = "C:\\MacOpsBackup\\font-$ts"
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
reg export "HKCU\\Control Panel\\Desktop" "$bakDir\\desktop-font-backup.reg" /y | Out-Null

# 切换为纯灰度抗锯齿（消除红蓝彩边）
Set-ItemProperty -Path "HKCU:\\Control Panel\\Desktop" -Name "FontSmoothing" -Value "2"
Set-ItemProperty -Path "HKCU:\\Control Panel\\Desktop" -Name "FontSmoothingType" -Value 1
Write-Output ("已备份至 $bakDir 并切换为纯灰度抗锯齿 (FontSmoothingType=1)，注销或重启后完全生效。")
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

**一键还原回默认 ClearType**：
```powershell
reg import "C:\MacOpsBackup\font-<时间戳>\desktop-font-backup.reg"
# 或：Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "FontSmoothingType" -Value 2
```
*(也可提醒用户可在 Windows 开始菜单搜「调整 ClearType 文本」微调对比度，注销重登后观察网页小字变化。)*
