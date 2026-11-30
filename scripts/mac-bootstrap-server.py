#!/usr/bin/env python3
"""
Mac 侧一次性局域网 HTTP 引导与自动回调服务（零外部依赖）。

作用：
1. 在 Mac 局域网端口监听带 16 位随机一次性 Token 的临时 HTTP 服务；
2. 用户只需在 Windows 上按 Win+R 粘贴一行极短命令，自动拉取引导脚本；
3. 若 Windows 当前不是管理员，脚本会自动落盘并以 RunAs 触发 UAC（用户只需点“是/同意”）；
4. 提权后全自动开启 OpenSSH Server、限制 Private 专用网放行、写入公钥并把 WIN_USER / HOSTNAME / LAN_IPs 自动回传给 Mac；
5. Mac 收到回调落盘 JSON 后立即关闭服务并退出，Token 自动失效。
"""

import argparse
import base64
import http.server
import json
import os
import secrets
import socket
import subprocess
import sys
import threading


def ensure_ssh_key(pubkey_path: str) -> str:
    """确保 Mac 专用 ed25519 密钥对存在，返回公钥文本。"""
    pubkey_path = os.path.expanduser(pubkey_path)
    privkey_path = pubkey_path[:-4] if pubkey_path.endswith(".pub") else pubkey_path + "_priv"
    ssh_dir = os.path.dirname(privkey_path)
    cm_dir = os.path.join(ssh_dir, "cm")
    os.makedirs(cm_dir, mode=0o700, exist_ok=True)
    os.chmod(ssh_dir, 0o700)

    if not os.path.exists(pubkey_path):
        subprocess.run(
            ["ssh-keygen", "-t", "ed25519", "-N", "", "-f", privkey_path, "-C", "mac-win-butler"],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    with open(pubkey_path, "r", encoding="utf-8") as f:
        key = f.read().strip()
    if not key.startswith("ssh-"):
        raise ValueError(f"无效的 SSH 公钥格式: {pubkey_path}")
    return key


def detect_mac_lan_ip() -> str:
    """优先获取 Mac 当前物理网卡局域网 IPv4。"""
    for iface in ("en0", "en1"):
        try:
            res = subprocess.run(
                ["ipconfig", "getifaddr", iface],
                capture_output=True,
                text=True,
                timeout=2,
            )
            ip = res.stdout.strip()
            if ip and not ip.startswith("127.") and not ip.startswith("169.254."):
                return ip
        except Exception:
            pass

    # 兜底：通过默认出口路由探测源 IP（不发送真实流量）
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("223.5.5.5", 53))
        ip = s.getsockname()[0]
        s.close()
        if ip and not ip.startswith("127."):
            return ip
    except Exception:
        pass
    raise RuntimeError("未能检测到 Mac 的局域网 IPv4，请确认已连接到 Wi-Fi 或有线局域网。")


def build_worker_ps1(pubkey: str, callback_url: str) -> str:
    """生成写入 Windows 临时目录执行（带中文绿色提示）的提权工作脚本正文。"""
    safe_pub = pubkey.replace("'", "''")
    safe_cb = callback_url.replace("'", "''")
    return f"""$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$PubKey = '{safe_pub}'
$CallbackUrl = '{safe_cb}'
$SelfTmp = Join-Path $env:TEMP 'mac-butler-init.ps1'

try {{
    Write-Host '=== Mac 管理 Windows 管家：一键初始化 OpenSSH ===' -ForegroundColor Cyan

    Write-Host '[1/5] 检查并安装系统内置 OpenSSH 服务器...' -ForegroundColor Cyan
    $sshd = Get-Service -Name 'sshd' -ErrorAction SilentlyContinue
    if (-not $sshd) {{
        $cap = Get-WindowsCapability -Online | Where-Object {{ $_.Name -like 'OpenSSH.Server*' }} | Select-Object -First 1
        if (-not $cap) {{
            throw '未找到系统 OpenSSH.Server 可选功能，请在 Windows 设置中手动添加 OpenSSH 服务器。'
        }}
        if ($cap.State -ne 'Installed') {{
            Write-Host '  正在安装 OpenSSH.Server（首次需要约 20~40 秒）...'
            Add-WindowsCapability -Online -Name $cap.Name | Out-Null
        }}
    }}

    Write-Host '[2/5] 启动 sshd 并设为开机自启...' -ForegroundColor Cyan
    Set-Service -Name 'sshd' -StartupType Automatic
    Start-Service -Name 'sshd'

    Write-Host '[3/5] 将活跃局域网设为专用(Private)以允许互访...' -ForegroundColor Cyan
    $activeAdapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object {{ $_.Status -eq 'Up' }}
    foreach ($ad in $activeAdapters) {{
        $prof = Get-NetConnectionProfile -InterfaceIndex $ad.ifIndex -ErrorAction SilentlyContinue
        if ($prof -and $prof.NetworkCategory -eq 'Public') {{
            Set-NetConnectionProfile -InterfaceIndex $ad.ifIndex -NetworkCategory Private
            Write-Host ('  已将网卡 [' + $ad.Name + '] 网络类型切换为 Private')
        }}
    }}

    Write-Host '[4/5] 仅向 Private 局域网放行 TCP 22 与 ICMP Ping...' -ForegroundColor Cyan
    $defRule = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue
    if ($defRule) {{
        Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -Profile Private -Enabled True | Out-Null
    }} else {{
        $custom = Get-NetFirewallRule -Name 'MacButler-OpenSSH-Private-In' -ErrorAction SilentlyContinue
        if (-not $custom) {{
            New-NetFirewallRule -Name 'MacButler-OpenSSH-Private-In' `
                -DisplayName 'MacButler OpenSSH (Private LAN Only)' `
                -Enabled True -Direction Inbound -Protocol TCP -LocalPort 22 `
                -Profile Private -Action Allow | Out-Null
        }} else {{
            Set-NetFirewallRule -Name 'MacButler-OpenSSH-Private-In' -Profile Private -Enabled True | Out-Null
        }}
    }}
    if (-not (Get-NetFirewallRule -Name 'MacButler-ICMP4-Private-In' -ErrorAction SilentlyContinue)) {{
        New-NetFirewallRule -Name 'MacButler-ICMP4-Private-In' `
            -DisplayName 'MacButler ICMPv4 Echo (Private LAN Only)' `
            -Enabled True -Direction Inbound -Protocol ICMPv4 -IcmpType 8 `
            -Profile Private -Action Allow | Out-Null
    }}

    Write-Host '[5/5] 写入 Mac 公钥并收紧文件权限...' -ForegroundColor Cyan
    $sshDir = 'C:\\ProgramData\\ssh'
    if (-not (Test-Path $sshDir)) {{ New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }}
    $authFile = Join-Path $sshDir 'administrators_authorized_keys'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $existing = @()
    if (Test-Path $authFile) {{
        $existing = @(Get-Content -Path $authFile -Encoding UTF8 | Where-Object {{ -not [string]::IsNullOrWhiteSpace($_) }})
    }}
    if ($existing -notcontains $PubKey) {{
        [System.IO.File]::WriteAllLines($authFile, ($existing + @($PubKey)), $utf8NoBom)
    }}
    & icacls.exe $authFile /inheritance:r /grant '*S-1-5-18:F' /grant '*S-1-5-32-544:F' | Out-Null
    if ($LASTEXITCODE -ne 0) {{ throw '使用 icacls 收紧公钥权限失败' }}
    Restart-Service -Name 'sshd'

    # 采集局域网 IPv4（排除 169.254 与回环）
    $lanIps = @()
    $ipDetails = @()
    foreach ($ad in $activeAdapters) {{
        $ips = Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object {{ $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '127.0.0.1' }}
        foreach ($item in $ips) {{
            $lanIps += $item.IPAddress
            $ipDetails += @{{ interface = $ad.Name; ip = $item.IPAddress }}
        }}
    }}

    $payloadObj = @{{
        win_user = $env:USERNAME
        hostname = $env:COMPUTERNAME
        lan_ips = $lanIps
        details = $ipDetails
    }}
    $jsonBody = $payloadObj | ConvertTo-Json -Depth 4 -Compress
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)

    Write-Host '正在将连接信息自动回传至 Mac...' -ForegroundColor Cyan
    Invoke-RestMethod -Uri $CallbackUrl -Method Post -Body $bodyBytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 10 | Out-Null

    Write-Host "`n[成功] Windows 端配置已完成并自动回传给 Mac！可以回到 Mac 对话回复「好了」。" -ForegroundColor Green
    Write-Host ("WIN_USER: " + $env:USERNAME)
    Write-Host ("HOSTNAME: " + $env:COMPUTERNAME)
    Write-Host ("WIN_LAN_IPS: " + ($lanIps -join ', '))
    Start-Sleep -Seconds 4
}} catch {{
    Write-Host ("`n[错误] " + $_.Exception.Message) -ForegroundColor Red
    Write-Host '请将错误截图或文字发给 Mac Agent，或按回车关闭。' -ForegroundColor Yellow
    Read-Host '按回车键退出'
    exit 1
}} finally {{
    if (Test-Path $SelfTmp) {{
        Remove-Item -Path $SelfTmp -Force -ErrorAction SilentlyContinue
    }}
}}
"""


def build_bootstrap_entry_ps1(worker_ps1: str) -> str:
    """
    生成纯 ASCII 入口脚本，规避 PowerShell 5.1 irm 编码问题：
    - 将内置 UTF-8 Worker 落盘为带 UTF-8 BOM 的临时 .ps1 文件；
    - 非管理员时自动用 Start-Process -Verb RunAs 弹出 UAC 让用户点“是”；
    - 已是管理员则直接执行。
    """
    worker_b64 = base64.b64encode(worker_ps1.encode("utf-8")).decode("ascii")
    return f"""$ErrorActionPreference = 'Stop'
$tmpFile = Join-Path $env:TEMP 'mac-butler-init.ps1'
$rawBytes = [System.Convert]::FromBase64String('{worker_b64}')
$workerText = [System.Text.Encoding]::UTF8.GetString($rawBytes)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($tmpFile, $workerText, $utf8Bom)

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {{
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmpFile
}} else {{
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tmpFile)
}}
"""


def main() -> int:
    parser = argparse.ArgumentParser(description="Mac 一次性局域网 HTTP 引导与自动回调服务")
    parser.add_argument("--port", type=int, default=18922, help="监听端口，默认 18922")
    parser.add_argument("--pubkey", default="~/.ssh/id_ed25519_win_butler.pub", help="Mac SSH 公钥路径")
    parser.add_argument("--out", default="/tmp/mac-win-butler-handshake.json", help="回调 JSON 落盘路径")
    parser.add_argument("--timeout", type=int, default=300, help="超时自动退出秒数，默认 300")
    args = parser.parse_args()

    pubkey = ensure_ssh_key(args.pubkey)
    mac_ip = detect_mac_lan_ip()
    token = secrets.token_hex(8)
    init_path = f"/{token}/init.ps1"
    cb_path = f"/{token}/callback"
    callback_url = f"http://{mac_ip}:{args.port}{cb_path}"
    bootstrap_url = f"http://{mac_ip}:{args.port}{init_path}"

    worker_ps1 = build_worker_ps1(pubkey, callback_url)
    entry_ps1 = build_bootstrap_entry_ps1(worker_ps1).encode("utf-8")

    state = {"done": False, "payload": None}
    done_event = threading.Event()

    class BootstrapHandler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format, *m_args):
            return

        def do_GET(self):
            if self.path == init_path:
                self.send_response(200)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.send_header("Content-Length", str(len(entry_ps1)))
                self.end_headers()
                self.wfile.write(entry_ps1)
                print(f"[INFO] Windows 已拉取一次性引导脚本 ({self.client_address[0]})", flush=True)
            else:
                self.send_response(404)
                self.end_headers()

        def do_POST(self):
            if self.path != cb_path:
                self.send_response(404)
                self.end_headers()
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length).decode("utf-8")
                data = json.loads(raw)
                if not isinstance(data, dict) or not data.get("win_user"):
                    raise ValueError("缺少 win_user 字段")
                os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
                with open(args.out, "w", encoding="utf-8") as f:
                    json.dump(data, f, ensure_ascii=False, indent=2)
                state["done"] = True
                state["payload"] = data
                resp = b'{"ok":true}'
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(resp)))
                self.end_headers()
                self.wfile.write(resp)
                done_event.set()
            except Exception as exc:
                err = json.dumps({"ok": False, "error": str(exc)}).encode("utf-8")
                self.send_response(400)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(err)))
                self.end_headers()
                self.wfile.write(err)

    class ReusableHTTPServer(http.server.ThreadingHTTPServer):
        allow_reuse_address = True

    server = ReusableHTTPServer(("0.0.0.0", args.port), BootstrapHandler)
    srv_thread = threading.Thread(target=server.serve_forever, daemon=True)
    srv_thread.start()

    print(f"MAC_LAN_IP={mac_ip}", flush=True)
    print(f"BOOTSTRAP_URL={bootstrap_url}", flush=True)
    print(f'WIN_ONELINER=powershell -NoProfile -ExecutionPolicy Bypass -Command "irm {bootstrap_url} | iex"', flush=True)
    print(f"HANDSHAKE_OUT={args.out}", flush=True)
    print(f"[INFO] 正在等待 Windows 运行引导命令并回传信息（超时 {args.timeout} 秒）...", flush=True)

    finished = done_event.wait(timeout=args.timeout)
    server.shutdown()
    server.server_close()

    if finished and state["done"]:
        payload = state["payload"]
        print(
            f"[PASS] 收到 Windows 自动回调: WIN_USER={payload.get('win_user')} "
            f"HOSTNAME={payload.get('hostname')} LAN_IPS={payload.get('lan_ips')}",
            flush=True,
        )
        return 0

    print("[TIMEOUT] 等待 Windows 回调超时，引导服务已自动关闭（可改用离线降级命令）。", file=sys.stderr, flush=True)
    return 2


if __name__ == "__main__":
    sys.exit(main())
