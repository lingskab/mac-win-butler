# 日常运维 2：磁盘空间扫描与 A/B/C/D 分级清理

全程基于 Windows 原生 PowerShell 5.1 + .NET `[System.IO]` 实现。**核心铁律**：只扫描不盲删，遇到任何个人目录或大文件必须经用户明确授权。

---

## 步骤 1：只读盘点全盘可用空间与大目录（避开 NTFS Junction 死循环）

Windows 用户目录下存在 `Documents and Settings`、`Application Data` 等历史重解析点（NTFS Junction），直接递归会死循环卡死。脚本内必须显式跳过带 `ReparsePoint` 属性的目录：

```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output "=== 各磁盘分区空间概况 ==="
Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | Select-Object DeviceID, VolumeName,
  @{N="Size_GB";E={[math]::Round($_.Size/1GB,2)}},
  @{N="Free_GB";E={[math]::Round($_.FreeSpace/1GB,2)}},
  @{N="Free_Pct";E={[math]::Round(($_.FreeSpace/$_.Size)*100,1)}} | Format-Table -AutoSize

function Get-SafeDirSizeGB([string]$root) {
  if (-not (Test-Path $root)) { return 0 }
  [int64]$bytes = 0
  $stack = New-Object System.Collections.Generic.Stack[string]
  $stack.Push($root)
  while ($stack.Count -gt 0) {
    $cur = $stack.Pop()
    try {
      $di = New-Object System.IO.DirectoryInfo($cur)
      if (($di.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
      foreach ($f in $di.EnumerateFiles()) { $bytes += $f.Length }
      foreach ($d in $di.EnumerateDirectories()) {
        if (($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) { $stack.Push($d.FullName) }
      }
    } catch {}
  }
  return [math]::Round($bytes / 1GB, 2)
}

Write-Output "=== 常见高占用与缓存候选扫描（GB） ==="
$candidates = @(
  @{ Cat="A1-当前用户Temp"; Path=$env:TEMP },
  @{ Cat="A2-系统Temp"; Path="C:\\Windows\\Temp" },
  @{ Cat="A3-更新下载缓存"; Path="C:\\Windows\\SoftwareDistribution\\Download" },
  @{ Cat="A4-系统错误转储"; Path="C:\\Windows\\Minidump" },
  @{ Cat="B1-AppDataLocal"; Path=$env:LOCALAPPDATA },
  @{ Cat="B2-AppDataRoaming"; Path=$env:APPDATA },
  @{ Cat="B3-ProgramData"; Path=$env:ProgramData },
  @{ Cat="C-Downloads下载目录"; Path=(Join-Path $env:USERPROFILE "Downloads") }
)
foreach ($c in $candidates) {
  $gb = Get-SafeDirSizeGB $c.Path
  if ($gb -ge 0.05) {
    Write-Output ("{0,-20} : {1,8:N2} GB  ({2})" -f $c.Cat, $gb, $c.Path)
  }
}

Write-Output "`n=== C: 盘用户目录与一级子目录占用 Top 12 ==="
$topDirs = @()
foreach ($base in @("C:\\", $env:USERPROFILE, $env:LOCALAPPDATA)) {
  Get-ChildItem -Path $base -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 } |
    ForEach-Object {
      $gb = Get-SafeDirSizeGB $_.FullName
      if ($gb -ge 1.0) { $topDirs += [PSCustomObject]@{ Path=$_.FullName; GB=$gb } }
    }
}
$topDirs | Sort-Object GB -Descending -Unique | Select-Object -First 15 | Format-Table -AutoSize
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

*(如检测到有 `B1/B2` 超过数 GB，再针对 `$env:LOCALAPPDATA`、`Tencent`/`WeChat`、`npm-cache`、`uv`、`pip`、`Chrome/Edge Cache` 做一轮精确子目录盘点，绝不把整块 `AppData` 笼统当缓存！)*

---

## 步骤 2：A / B / C / D 分级汇报与 `[PAUSE FOR USER]` 确认

严格按如下 4 档向用户展示清单一览（含精确路径、占用 GB 与清理影响）：

| 档位 | 定义 | 示例 | 默认策略 |
| :--- | :--- | :--- | :--- |
| **A 档（系统安全可清）** | 系统与更新遗留临时文件，清空后不影响任何应用 | 用户 `Temp`、`Windows\Temp`、已安装完的 `SoftwareDistribution\Download`、回收站、`Windows.old` | 推荐全清 |
| **B 档（应用缓存/日志）** | 包管理器缓存、浏览器缓存、日志、`CrashDumps`、升级残留 | `pip/npm/uv` 缓存、Chrome `Code Cache`、软件安装包缓存（明确告知各自影响） | 按条推荐 |
| **C 档（大型应用/游戏/下载）** | 占几十 GB 的软件、游戏库、`Downloads` 里的旧安装包（逐条编号 `C1/C2...`） | 某大型游戏、旧 ISO 镜像、很久没用的模拟器 | **逐项问用户** |
| **D 档（个人数据保护区）** | 文档、桌面、图片、视频、**微信/QQ/飞书聊天记录文件夹** | `Documents`、`Desktop`、`Pictures`、`WeChat Files` | **默认严禁碰** |

### `[PAUSE FOR USER]` 暂停引导模板

> 已盘点完磁盘占用（当前 C 盘剩余 **`<BEFORE_FREE_GB>` GB**）。以上清单已按 A / B / C / D 四档标明大小与影响：
> - 请回复你要清理的编号或档位（例如：**「A、B 全清，C 只清 C2，D 不动」**），未得到你确认前我不会删除任何文件。

---

## 步骤 3：精准执行已确认项并汇报实测释放空间

根据用户确认的条目精准执行清理（如涉及 `C:\Windows\SoftwareDistribution\Download`，先 `Stop-Service wuauserv,bits -Force`，清理后再 `Start-Service wuauserv,bits`；回收站可用 `Clear-RecycleBin -Force -ErrorAction SilentlyContinue`），并立刻输出前后对比：

```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
# 按用户确认的路径逐条安全删除示例：
# Remove-Item -Path "$env:TEMP\\*" -Recurse -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='\''C:'\''" |
  Select-Object DeviceID, @{N="Free_GB";E={[math]::Round($_.FreeSpace/1GB,2)}} | Format-Table -AutoSize
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

**汇报格式要求**：列出「清理前可用 `X.XX GB` → 清理后可用 `Y.YY GB` → 净释放 **`Z.ZZ GB`**」，并明确说明 D 档个人数据未被触碰。
