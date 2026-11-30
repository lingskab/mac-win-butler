# 日常运维 3：Wi-Fi 频段、信道与双端网速延迟调优

全程基于 Windows 原生 `netsh` / PowerShell 5.1 与 Mac 原生命令实现。核心思路：**先诊后治（抓真瓶颈：2.4G vs 5G、拥堵、省电模式），备份再改，改完必测双端前后数据（绝不乱开抢空口参数）**。

---

## 步骤 1：双端网络体检与基准测试

### 1.1 Mac 端本地 Wi-Fi 与网关基线
```bash
echo "=== Mac 当前 Wi-Fi 概览 ==="
system_profiler SPAirPortDataType 2>/dev/null | grep -A 14 "Current Network Information:" | head -n 16
ROUTER_IP=$(route -n get default 2>/dev/null | awk '/gateway:/{print $2; exit}')
echo "默认网关: ${ROUTER_IP:-未知}"
[ -n "${ROUTER_IP:-}" ] && ping -c 10 -i 0.2 "$ROUTER_IP"
```

### 1.2 Windows 端无线状态、周边信道扫描与有线口检测
```bash
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output "=== Windows 当前物理网卡状态 ==="
Get-NetAdapter -Physical | Select-Object Name, InterfaceDescription, Status, LinkSpeed | Format-Table -AutoSize

Write-Output "=== Windows 当前 WLAN 详情 ==="
netsh wlan show interfaces

Write-Output "=== Windows 周边 Wi-Fi 信道分布（看 2.4G/5G 拥堵情况） ==="
netsh wlan show networks mode=bssid | Select-String -Pattern "SSID|Network type|Radio type|Signal|Channel|Channel Utilization"

Write-Output "=== Windows 无线网卡是否开启随机硬件地址与高级属性列表 ==="
$wlan = Get-NetAdapter -Physical | Where-Object { $_.PhysicalMediaType -match "802\.11|Wireless" -or $_.Name -like "*Wi-Fi*" -or $_.Name -eq "WLAN" } | Select-Object -First 1
if ($wlan) {
  Get-NetAdapterAdvancedProperty -Name $wlan.Name |
    Where-Object { $_.RegistryKeyword -match "Band|Roaming|Roam|Power|MIMO|Packet|Channel|Width|Throughput" } |
    Select-Object RegistryKeyword, DisplayName, DisplayValue | Format-Table -AutoSize
}

$gw = (Get-NetRoute -DestinationPrefix "0.0.0.0/0" | Sort-Object RouteMetric | Select-Object -First 1).NextHop
if ($gw) {
  Write-Output "=== Windows Ping 网关 ($gw) 10 次 ==="
  ping -n 10 $gw
}
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

---

## 步骤 2：诊断最常见的 4 大瓶颈

根据上面数据，优先排查真正影响速度与延迟的头号元凶：
1. **Windows 误连 2.4GHz（最常见原因）**：协商速率常卡在 `144–287 Mbps`、信道利用率 >50%、Ping 网关动辄 `15–50ms`。应优先切换到路由器 **`5G` 热点**（如找不到独立 5G 名，建议进路由器关闭「双频合一」拆分出 `_5G`）。
2. **有闲置千兆 / 2.5G 有线口**：若台式机主板有闲置有线网卡，插网线直连路由器比任何 Wi-Fi 调优更稳（延迟 `<1ms` 且不和 Mac 抢空口）。
3. **网卡默认节能模式拉高延迟**：如 `MIMOPowerSaveMode` 开启了省电 SMPS、或 `RoamAggressiveness` 过高导致在临界信号反复切 AP。
4. **同信道光猫/邻居干扰**：如果周边同一 5G 信道已有高强度（>-50 dBm）多余 AP（常见于未关闭的光猫自带 Wi-Fi），即使本机调优也会周期性丢包。

### 若 Windows 需要从 2.4G 切到 5G：`[PAUSE FOR USER]`
**严禁索取或导出 Wi-Fi 明文密码**，请用户在 Windows 桌面自行切换：
> 请在 Windows 右下角任务栏点击 Wi-Fi 图标：
> 1. 连接到你的 **5GHz** Wi-Fi（如果路由器没分 2.4G/5G 名字，建议先在路由器后台拆开）；
> 2. 点击原有 2.4GHz Wi-Fi 取消勾选「**自动连接**」，防止以后又自动跳回低速频段；
> 3. 建议在 5GHz Wi-Fi 属性中关闭「**随机硬件地址**」并将网络配置文件保留为「**专用网络（Private）**」，以免切换后 IP 改变或被防火墙拦截；
> 完成后回复 **`好了`**（如 IP 变了请一并贴出新 IP，我会自动更新 `~/.ssh/config`）。

*(若用户回复后 IP 发生变化，先按需更新 `~/.ssh/config` 中 `Host win-lan` 的 `HostName` 并验证 `ssh win-lan hostname`。) *

---

## 步骤 3：网卡高级属性安全调优（先全量备份，严禁踩空口坑）

只有征得用户同意调优无线网卡参数后，才执行以下操作（先导出完整 `wlan-backup.json`，再用稳妥的兼容性名称匹配设置）：

### 必须遵守的血泪红线
- **严禁启用「吞吐量助推器（`ThroughputBoosterEnabled`）」**：实测 Intel 等网卡打开后会强势抢占同 5GHz 信道空口，造成同路由器下的 **Mac 出现 30%–80% 严重丢包**！必须保持 **`Disabled / 已禁用`**。

### 推荐安全参数（具体 `DisplayValue` 需以步骤 1 读到的网卡实际可选值为准）
- `RoamingPreferredBandType`（首选频带） → **首选 5GHz 频带**（注意不要选错「仅 2.4GHz」）
- `MIMOPowerSaveMode`（MIMO 节能模式） → **无 SMPS**（关闭天线省电休眠）
- `RoamAggressiveness`（漫游主动性） → **最低值**（避免桌机无谓扫描切信道造成瞬间卡顿）
- `*PacketCoalescing`（数据包合并） → **已禁用**（降低交互型小包缓冲延迟）

```bash
# 先导出原参数备份 + 应用调优（请用步骤 1 查到的 ValidRegistryValues 精确写入）
PS_B64=$(python3 -c '
import base64
s = """
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$wlan = Get-NetAdapter -Physical | Where-Object { $_.PhysicalMediaType -match "802\\.11|Wireless" -or $_.Name -like "*Wi-Fi*" -or $_.Name -eq "WLAN" } | Select-Object -First 1
if (-not $wlan) { throw "未找到物理无线网卡" }
$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$bakDir = "C:\\MacOpsBackup\\wlan-$ts"
New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
$bakFile = Join-Path $bakDir "wlan-backup.json"
Get-NetAdapterAdvancedProperty -Name $wlan.Name |
  Select-Object RegistryKeyword, RegistryValue, DisplayName, DisplayValue |
  ConvertTo-Json -Depth 4 | Set-Content -Path $bakFile -Encoding UTF8
Write-Output ("已备份原始网卡属性至: " + $bakFile)

# 先查看推荐关键字的合法可选值（RegistryValue / DisplayValue 随驱动版本略异）
Get-NetAdapterAdvancedProperty -Name $wlan.Name |
  Where-Object { $_.RegistryKeyword -in @("RoamingPreferredBandType","MIMOPowerSaveMode","RoamAggressiveness","*PacketCoalescing","ThroughputBoosterEnabled") } |
  Select-Object RegistryKeyword, DisplayName, DisplayValue, ValidDisplayValues | Format-List
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

确认好 `ValidDisplayValues` 后，经用户确认使用 `Set-NetAdapterAdvancedProperty -Name "<WLAN>" -RegistryKeyword "<Key>" -DisplayValue "<精确合法值>"` 逐项应用（注意应用期间无线网卡会瞬断 2–4 秒，不要在命令里同时把 `ThroughputBoosterEnabled` 设为开启）。

---

## 步骤 4：改后双端同步验收与前后对比表

调优完成后，**必须同时复测 Mac 与 Windows**，确认 Windows 提速的同时没有拖累 Mac：
1. Mac 端 `ping -c 15 -i 0.25 <ROUTER_IP>`（确认 `0%` 丢包且无 200ms 周期抖动；如果突然出现丢包，立即对比关闭 `*PacketCoalescing` 或还原 `MIMOPowerSaveMode`）；
2. Windows 端 `netsh wlan show interfaces`（检查新协商速率 `Receive/Transmit rate`、信道与 Rssi）及 `ping -n 10 <ROUTER_IP>`；
3. Mac → Windows 局域网直连测试：`ping -c 10 -i 0.2 <WIN_LAN_IP>`，以及可选 20MB 临时压缩包 `scp` 测真实内网吞吐（测完删除双端临时包）。

输出清晰的 **优化前 vs 优化后对比表**，并注明回滚方式（从 `C:\MacOpsBackup\wlan-<时间戳>\wlan-backup.json` 按 `RegistryKeyword` 与原 `RegistryValue` 写回即可恢复）。
