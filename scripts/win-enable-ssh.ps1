<#
.SYNOPSIS
    Windows 一键开启内置 OpenSSH 服务端并绑定 Mac 公钥（仅限专用/家庭局域网）
.DESCRIPTION
    适用于 mac-win-butler 前置建联，全程不安装任何第三方软件或后台 Agent。
    请右键「Windows 终端 / PowerShell」选择「以管理员身份运行」后执行本脚本。
#>
[CmdletBinding()]
param(
    [string]$PublicKey = "",
    [switch]$AutoElevate
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# 1. 校验管理员权限（如带 -AutoElevate 参数，则自动弹出 UAC 提权，用户只需点“是”）
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    if ($AutoElevate -and $PSCommandPath) {
        $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath)
        if (-not [string]::IsNullOrWhiteSpace($PublicKey)) {
            $argList += @("-PublicKey", $PublicKey)
        }
        Write-Host "[提示] 正在请求管理员权限，请在弹出的授权窗口点击「是」..." -ForegroundColor Yellow
        Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList
        exit 0
    }
    Write-Host "[错误] 当前不是管理员权限。请右键 PowerShell / 终端选择「以管理员身份运行」，或追加 -AutoElevate 参数后重试。" -ForegroundColor Red
    exit 1
}

# 2. 获取并校验 Mac SSH 公钥
if ([string]::IsNullOrWhiteSpace($PublicKey)) {
    $PublicKey = Read-Host "请粘贴 Mac 生成的 SSH 公钥（以 ssh-ed25519 或 ssh-rsa 开头）"
}
$PublicKey = $PublicKey.Trim()
if ($PublicKey -notmatch '^ssh-(ed25519|rsa|ecdsa)\s+[A-Za-z0-9+/=]+') {
    Write-Host "[错误] 公钥格式无效，请确认完整复制了 .pub 文件整行内容。" -ForegroundColor Red
    exit 1
}

Write-Host "`n[1/5] 检查并安装系统内置 OpenSSH 服务器..." -ForegroundColor Cyan
$sshdSvc = Get-Service -Name "sshd" -ErrorAction SilentlyContinue
if (-not $sshdSvc) {
    $cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like "OpenSSH.Server*" } | Select-Object -First 1
    if (-not $cap) {
        Write-Host "[错误] 未找到 OpenSSH.Server 系统功能包，请在「系统 -> 可选功能」手动添加「OpenSSH 服务器」。" -ForegroundColor Red
        exit 1
    }
    if ($cap.State -ne "Installed") {
        Write-Host "正在安装 OpenSSH.Server（首次需要几十秒，请稍候）..."
        Add-WindowsCapability -Online -Name $cap.Name | Out-Null
    }
}

Write-Host "[2/5] 启动 sshd 服务并设为开机自启..." -ForegroundColor Cyan
Set-Service -Name "sshd" -StartupType Automatic
Start-Service -Name "sshd"

Write-Host "[3/5] 将当前活跃物理/无线网络设为「专用(Private)」以允许局域网互访..." -ForegroundColor Cyan
$activeAdapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq "Up" }
foreach ($ad in $activeAdapters) {
    $prof = Get-NetConnectionProfile -InterfaceIndex $ad.ifIndex -ErrorAction SilentlyContinue
    if ($prof -and $prof.NetworkCategory -eq "Public") {
        Set-NetConnectionProfile -InterfaceIndex $ad.ifIndex -NetworkCategory Private
        Write-Host "  已将网卡 [$($ad.Name)] 的网络类型从 Public 切换为 Private"
    }
}

Write-Host "[4/5] 收紧防火墙：仅允许 Private 局域网访问 TCP 22 与 ICMP Ping..." -ForegroundColor Cyan
$defaultSshRule = Get-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -ErrorAction SilentlyContinue
if ($defaultSshRule) {
    Set-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -Profile Private -Enabled True | Out-Null
} else {
    $customRule = Get-NetFirewallRule -Name "MacButler-OpenSSH-Private-In" -ErrorAction SilentlyContinue
    if (-not $customRule) {
        New-NetFirewallRule -Name "MacButler-OpenSSH-Private-In" `
            -DisplayName "MacButler OpenSSH (Private LAN Only)" `
            -Enabled True -Direction Inbound -Protocol TCP -LocalPort 22 `
            -Profile Private -Action Allow | Out-Null
    } else {
        Set-NetFirewallRule -Name "MacButler-OpenSSH-Private-In" -Profile Private -Enabled True | Out-Null
    }
}

$icmpRule = Get-NetFirewallRule -Name "MacButler-ICMP4-Private-In" -ErrorAction SilentlyContinue
if (-not $icmpRule) {
    New-NetFirewallRule -Name "MacButler-ICMP4-Private-In" `
        -DisplayName "MacButler ICMPv4 Echo (Private LAN Only)" `
        -Enabled True -Direction Inbound -Protocol ICMPv4 -IcmpType 8 `
        -Profile Private -Action Allow | Out-Null
}

Write-Host "[5/5] 写入免密公钥并设置安全权限..." -ForegroundColor Cyan
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$sshDir = "C:\ProgramData\ssh"
if (-not (Test-Path $sshDir)) {
    New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
}

# 核心避坑：Windows 管理员组成员必须写入 administrators_authorized_keys 且严格限制权限
$authFile = Join-Path $sshDir "administrators_authorized_keys"
$existingKeys = @()
if (Test-Path $authFile) {
    $existingKeys = Get-Content -Path $authFile -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
}
if ($existingKeys -notcontains $PublicKey) {
    $newLines = @($existingKeys) + @($PublicKey)
    [System.IO.File]::WriteAllLines($authFile, $newLines, $utf8NoBom)
    Write-Host "  已追加公钥至: $authFile"
} else {
    Write-Host "  公钥已存在于: $authFile（跳过重复写入）"
}

# 使用跨语言通用 SID（*S-1-5-18 = SYSTEM，*S-1-5-32-544 = Administrators）收紧权限并禁用继承
& icacls.exe $authFile /inheritance:r /grant "*S-1-5-18:F" /grant "*S-1-5-32-544:F" | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "[错误] 使用 icacls 收紧公钥文件权限失败，请手动检查 $authFile 权限。" -ForegroundColor Red
    exit 1
}

Restart-Service -Name "sshd"

# 收集活跃物理网卡的 IPv4 地址（排除 169.254 链路本地地址）
$lanIps = @()
foreach ($ad in $activeAdapters) {
    $ips = Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike "169.254.*" -and $_.IPAddress -ne "127.0.0.1" } |
        Select-Object -ExpandProperty IPAddress
    foreach ($ip in $ips) {
        $lanIps += "$ip ($($ad.Name))"
    }
}

Write-Host "`n==================== 初始化完成 ====================" -ForegroundColor Green
Write-Host "请将以下三行发回给你的 Mac Agent：" -ForegroundColor Yellow
Write-Host "WIN_USER: $env:USERNAME"
Write-Host "HOSTNAME: $env:COMPUTERNAME"
Write-Host ("WIN_LAN_IPS: " + ($lanIps -join ", "))
Write-Host "====================================================" -ForegroundColor Green
