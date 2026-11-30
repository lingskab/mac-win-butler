# 按需模块 2：跨网直连与固定内网 IP（Tailscale）

> **触发条件**：仅当用户主动提出「离开家不在同一 Wi-Fi 下也要用 Mac 管 Windows」或「Windows 局域网 IP 经常变化导致连不上」时才读取并执行本模块。

---

## 步骤 1：双端安装 Tailscale

1. **Mac 端**：
   - 有 Homebrew：`brew install --cask tailscale && open -a Tailscale`
   - 或从 Tailscale 官网下载 macOS 安装包安装后打开。
2. **Windows 端（经现有局域网 SSH 自动装）**：
   ```bash
   PS_B64=$(python3 -c '
   import base64
   s = """
   [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
   if (Get-Command tailscale -ErrorAction SilentlyContinue) {
     Write-Output "Windows 已安装 Tailscale"
   } elseif (Get-Command winget -ErrorAction SilentlyContinue) {
     winget install --id Tailscale.Tailscale -e --accept-source-agreements --accept-package-agreements
   } else {
     Write-Output "NEED_MANUAL_INSTALL"
   }
   """
   print(base64.b64encode(s.encode("utf-16-le")).decode("ascii"))
   ')
   ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
   ```

---

## 步骤 2：`[PAUSE FOR USER]` 双端登录同一个 Tailscale 账号

> 1. 在 **Mac 菜单栏**点击 Tailscale 图标 → **Log in...**，用浏览器完成登录（如 Google / GitHub / Apple / 邮箱）；
> 2. 在 **Windows 右下角托盘**打开 Tailscale → **Log in...**，使用**同一个账号**登录；
> 完成后回复 **`好了`**，我来自动读取双端分配到的固定虚拟 IP（`100.x.y.z`）。

---

## 步骤 3：配置固定 SSH 主入口与放行 Tailscale 网段规则

收到用户回复后，读取 Windows 的 Tailscale IP 并写为主入口 `Host win`（保留 `Host win-lan` 作为局域网兜底）：

```bash
WIN_TS_IP=$(ssh -o BatchMode=yes win-lan "tailscale ip -4" | head -n 1 | tr -d '\r\n ')
echo "Windows Tailscale IP: ${WIN_TS_IP:-未获取到}"
```

1. **在 `~/.ssh/config` 新增 `Host win`**：`HostName <WIN_TS_IP>`，复用同一套 `~/.ssh/id_ed25519_win_butler` 与 `ControlMaster` 参数。
2. **仅向 Tailscale 接口/网段放行防火墙（不暴露公网）**：在 Windows 防火墙为 OpenSSH (`TCP 22`)、ICMPv4、Deskflow (`TCP 24800`) 规则追加 `-RemoteAddress 100.64.0.0/10,LocalSubnet` 或确保 Tailscale 虚拟网卡接口配置为 `Private`。
3. **关键代理防冲突提示（如任意一端开了 Clash / Mihomo / v2rayN TUN 模式）**：
   - 必须提醒用户（或经授权修改）在代理的 `route-exclude-address` / `RouteExcludeAddress` 中保留 **`100.64.0.0/10`** 与 **`192.168.0.0/16`**，否则 Tailscale 流量会被代理抢走导致跨网断连。

---

## 步骤 4：验收

```bash
ping -c 3 <WIN_TS_IP>
ssh -o BatchMode=yes win hostname | tr -d '\r'
```
