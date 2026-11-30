# 日常运维 1：内存体检与开机自启瘦身

全程基于 Windows 原生 PowerShell 5.1 实现，无需额外软件。严格执行：**只读体检 → 自动备份 → 分级建议并等待确认 → 执行瘦身 → 对比报告**。

---

## 步骤 1：只读体检（内存占用 + 全量自启盘点 + 自动备份）

通过 UTF-16LE Base64 编码执行以下命令，一次采集系统内存、Top 15 高内存进程与三处常见开机自启项（注册表 `Run`、启动文件夹、非微软启用中的计划任务），并自动导出备份至 `C:\MacOpsBackup\startup-<timestamp>\startup-backup.json`：

```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$os = Get-CimInstance Win32_OperatingSystem
$totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$usedPct = [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 1)
Write-Output "=== 内存概览 ==="
Write-Output "总内存: ${totalGB} GB | 当前可用: ${freeGB} GB | 已用: ${usedPct}%"

Write-Output "`n=== 内存占用 Top 15 进程 ==="
Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 |
  Select-Object Name, Id, @{N="Mem_MB";E={[math]::Round($_.WorkingSet64/1MB,1)}} |
  Format-Table -AutoSize

$items = @()
$runPaths = @(
  "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
  "HKLM:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
  "HKLM:\\Software\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Run"
)
foreach ($rp in $runPaths) {
  if (Test-Path $rp) {
    $props = Get-ItemProperty -Path $rp
    foreach ($p in $props.PSObject.Properties) {
      if ($p.Name -notin @("PSPath","PSParentPath","PSChildName","PSDrive","PSProvider")) {
        $items += [PSCustomObject]@{ Source="RegistryRun"; Location=$rp; Name=$p.Name; Command=[string]$p.Value }
      }
    }
  }
}
$startupDirs = @(
  [Environment]::GetFolderPath("Startup"),
  [Environment]::GetFolderPath("CommonStartup")
)
foreach ($sd in $startupDirs) {
  if ($sd -and (Test-Path $sd)) {
    Get-ChildItem -Path $sd -File -ErrorAction SilentlyContinue | ForEach-Object {
      $items += [PSCustomObject]@{ Source="StartupFolder"; Location=$sd; Name=$_.Name; Command=$_.FullName }
    }
  }
}
Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
  $_.State -ne "Disabled" -and $_.TaskPath -notlike "\\Microsoft\\*" -and
  ($_.Triggers | Where-Object { $_.CimClass.CimClassName -match "Logon|Boot" })
} | ForEach-Object {
  $act = ($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join "; "
  $items += [PSCustomObject]@{ Source="ScheduledTask"; Location=$_.TaskPath; Name=$_.TaskName; Command=$act }
}

$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$bakDir = "C:\\MacOpsBackup\\startup-$ts"
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
$bakFile = Join-Path $bakDir "startup-backup.json"
$items | ConvertTo-Json -Depth 4 | Set-Content -Path $bakFile -Encoding UTF8
Write-Output "`n=== 开机自启清单（已自动备份至 $bakFile） ==="
$idx = 1
foreach ($it in $items) {
  Write-Output ("[{0}] ({1}) {2} -> {3}" -f $idx, $it.Source, $it.Name, $it.Command)
  $idx++
}
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

---

## 步骤 2：分级建议与 `[PAUSE FOR USER]` 确认

将扫描到的进程与自启项按以下三档整理呈现给用户（严禁替用户擅自删除任何项目）：

- **A. 建议关闭（常见拖慢启动项）**：各类软件后台驻留升级程序（Updater）、闲置网盘/影音客户端开机自启、非必要的游戏平台自启（Steam / Epic / 各类加速器）等。
- **B. 谨慎评估（按需自留）**：常用聊天工具、云同步工具、效率插件（如 PowerToys）。
- **C. 严禁关闭（核心保命项，默认跳过）**：系统安全中心、显卡/声卡/无线网卡驱动伴侣、输入法、**OpenSSH (`sshd`)**、**Deskflow**（键鼠协同）、Tailscale（若用户已装）等。

### `[PAUSE FOR USER]` 暂停引导模板

> 已完成扫描并备份原始自启列表至 `C:\MacOpsBackup\startup-<时间戳>\startup-backup.json`。
> 请对照上面编号告诉我要处理哪些项目（例如回复：**「禁用 2、4、7，其他保留」**，或告知需要结束的高占用后台进程），确认后我再执行。

---

## 步骤 3：安全执行瘦身与前后对比

收到用户明确勾选后，按项目来源稳妥禁用（注册表项删除并记录原值以便恢复、计划任务用 `Disable-ScheduledTask` 而非删任务、启动文件夹快捷方式移入备份目录而非永久删除）：

```bash
# 示例：按用户确认的注册表 Name 或计划任务名生成精准脚本执行（切勿盲目批量清空）
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
# 示例：移除用户同意关闭的 HKCU Run 键值
# Remove-ItemProperty -Path "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run" -Name "<TARGET_NAME>" -ErrorAction Stop
# 示例：禁用用户同意关闭的计划任务
# Disable-ScheduledTask -TaskName "<TASK_NAME>" -TaskPath "<TASK_PATH>" | Out-Null
# 示例：将启动文件夹文件移动到本次备份目录
# Move-Item -Path "<SHORTCUT_FULL_PATH>" -Destination "C:\\MacOpsBackup\\startup-<TS>\\" -Force

$os = Get-CimInstance Win32_OperatingSystem
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
Write-Output ("当前可用内存: ${freeGB} GB / ${totalGB} GB")
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

最后向用户汇总：
1. 已禁用的自启项与原值备份位置；
2. 优化前后可用内存对比；
3. **一键回滚说明**：任何被误关的条目均可从 `C:\MacOpsBackup\startup-<时间戳>\startup-backup.json` 中读取 `Location / Name / Command` 用 `Set-ItemProperty` 或 `Enable-ScheduledTask` 恢复。
