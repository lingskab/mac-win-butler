#!/usr/bin/env bash
# Mac 管理 Windows 局域网管家：前置连通性与键鼠协同快速体检脚本

set -u

HOST_ALIAS="${1:-win-lan}"
SSH_CFG="$HOME/.ssh/config"

echo "=== [1/4] Mac 端本地网络与 SSH 配置检查 ==="
MAC_WIFI_IP=$(ipconfig getifaddr en0 2>/dev/null || true)
MAC_ETH_IP=$(ipconfig getifaddr en1 2>/dev/null || true)
echo "Mac IPv4 (en0/en1): ${MAC_WIFI_IP:-无} / ${MAC_ETH_IP:-无}"

if [ -f "$SSH_CFG" ] && grep -qE "^[[:space:]]*Host[[:space:]]+${HOST_ALIAS}([[:space:]]|$)" "$SSH_CFG"; then
  WIN_IP=$(ssh -G "$HOST_ALIAS" 2>/dev/null | awk '/^hostname /{print $2; exit}')
  echo "[PASS] ~/.ssh/config 已配置 Host $HOST_ALIAS (目标 IP: ${WIN_IP:-未知})"
else
  echo "[PENDING] ~/.ssh/config 尚未配置 Host $HOST_ALIAS —— 请先执行 setup/01-lan-ssh-connect.md"
  exit 0
fi

echo ""
echo "=== [2/4] 局域网 SSH 免密连通与延迟测试 ==="
if [ -n "${WIN_IP:-}" ]; then
  if PING_OUT=$(ping -c 3 -W 1000 "$WIN_IP" 2>&1); then
    echo "$PING_OUT" | grep -E "packet loss|round-trip"
  else
    echo "[WARN] Ping $WIN_IP 未收到响应（可能防火墙未开 ICMP 或 IP 已变）"
  fi
fi

WIN_HOST=$(ssh -o BatchMode=yes -o ConnectTimeout=4 "$HOST_ALIAS" "hostname" 2>/dev/null | tr -d '\r\n ')
if [ -n "$WIN_HOST" ]; then
  echo "[PASS] 免密 SSH 已打通，Windows 主机名: $WIN_HOST"
else
  echo "[PENDING] SSH 无法免密连接 $HOST_ALIAS —— 请按 setup/01-lan-ssh-connect.md 排查公钥、IP 或代理"
  exit 1
fi

echo ""
echo "=== [3/4] Mac 端 Deskflow 键鼠协同状态 ==="
if [ -d "/Applications/Deskflow.app" ]; then
  echo "[PASS] Mac 已安装 Deskflow.app"
else
  echo "[PENDING] Mac 未安装 Deskflow.app —— 请执行 setup/02-deskflow-kvm-clipboard.md"
fi

if pgrep -fi "deskflow" >/dev/null 2>&1; then
  echo "[PASS] Mac Deskflow 进程正在运行"
else
  echo "[PENDING] Mac Deskflow 尚未运行"
fi

if lsof -nP -iTCP:24800 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "[PASS] Mac TCP 24800 端口监听中（Server 就绪）"
else
  echo "[INFO] Mac TCP 24800 未监听（若刚打开或 Windows 作为 Server 请忽略，否则检查 Deskflow 配置）"
fi

echo ""
echo "=== [4/4] Windows 端系统概况与 Deskflow 状态 ==="
PS_B64=$(python3 -c '
import base64
s = """
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$os = Get-CimInstance Win32_OperatingSystem
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
$dfExe = @(
  "$env:ProgramFiles\\Deskflow\\deskflow.exe",
  "$env:LOCALAPPDATA\\Programs\\Deskflow\\deskflow.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
$dfProc = Get-Process -Name "*deskflow*" -ErrorAction SilentlyContinue | Select-Object -First 1
$dfRule = Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object {
  $_.Enabled -eq "True" -and ($_.Name -eq "MacButler-Deskflow-Private-In" -or $_.DisplayName -like "*Deskflow*")
} | Select-Object -First 1
Write-Output ("OS: " + $os.Caption + " (" + $os.OSArchitecture + ")")
Write-Output ("Memory: " + $freeGB + " GB free / " + $totalGB + " GB total")
Write-Output ("WinDeskflowInstalled: " + [bool]$dfExe)
Write-Output ("WinDeskflowRunning: " + [bool]$dfProc)
Write-Output ("WinDeskflowFirewallRule: " + [bool]$dfRule)
"""
print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
')
ssh -o BatchMode=yes -o ConnectTimeout=5 "$HOST_ALIAS" "powershell -NoProfile -EncodedCommand $PS_B64" 2>/dev/null | tr -d '\r'
