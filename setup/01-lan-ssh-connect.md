# 前置必备 1：Mac 预备与一键免手敲局域网建联

目标：尽可能把工作留在 Mac 端完成——Mac 先准备好所需安装包与临时引导服务，Windows 端用户只需按 `Win + R` 粘贴**一行极短命令**并在弹出授权框时**点一下「是（同意）」**，即可自动开启系统原生 `OpenSSH`、写入公钥并把 IP 回传给 Mac。

---

## 步骤 1：Mac 端预备程序与离线安装包

在 Mac 先运行预装脚本，自动通过 Homebrew（无则走 GitHub Releases）为 Mac 安装 Deskflow，并提前缓存 Windows 安装包：

```bash
bash ./scripts/mac-prepare-apps.sh
```

记下最后输出的 `MAC_DESKFLOW_READY` 与 `WIN_DESKFLOW_INSTALLER`（后续前置 2 直接 `scp` 秒传给 Windows，无需在 Windows 上现找安装包）。

---

## 步骤 2：启动 Mac 一次性局域网引导服务

在后台启动 `./scripts/mac-bootstrap-server.py`（自动生成专用密钥 `~/.ssh/id_ed25519_win_butler`、绑定随机 16 位一次性 Token、并在 300 秒内等待回调）：

```bash
rm -f /tmp/mac-win-butler-handshake.json /tmp/mac-butler-bootstrap.log
nohup python3 ./scripts/mac-bootstrap-server.py \
  --port 18922 \
  --out /tmp/mac-win-butler-handshake.json \
  --timeout 300 > /tmp/mac-butler-bootstrap.log 2>&1 &
BOOT_PID=$!

# 等待最多 5 秒输出 WIN_ONELINER
for i in $(seq 1 10); do
  if grep -q "^WIN_ONELINER=" /tmp/mac-butler-bootstrap.log 2>/dev/null; then
    break
  fi
  sleep 0.5
done
cat /tmp/mac-butler-bootstrap.log
```

从输出中读取 `WIN_ONELINER=` 后面的整段命令行。

---

## 步骤 3：`[PAUSE FOR USER]` Windows 只需复制一行 + 点同意

将上一步生成的 `WIN_ONELINER` 发给用户并立刻停下来等待（如果 Mac 弹出「是否允许 Python 接受传入网络连接」，提示用户点一下**「允许」**）：

> 请在你的 Windows 电脑上只做这一步：
> 1. 按键盘 **`Win + R`** 打开「运行」框；
> 2. 粘贴下面这一行命令并按回车：
>    ```text
>    <填入 WIN_ONELINER 内容>
>    ```
> 3. 弹出「是否允许此应用对你的设备进行更改」时，**点击「是」同意**；
> 4. 看到绿色成功提示自动关闭（或提示已完成）后，直接回复 **`好了`** 即可！

---

## 步骤 4：读取自动回调并配置 Mac `~/.ssh/config`

收到用户回复「好了」后，立刻读取 `/tmp/mac-win-butler-handshake.json`（若尚未生成可稍等 2–3 秒并复查日志）：

```bash
cat /tmp/mac-win-butler-handshake.json
```

从 JSON 中提取 `win_user` 与首选局域网 IP（取 `lan_ips[0]`，优先 `192.168.*` / `10.*` / `172.16-31.*` 物理网卡地址），清理 `\r\n` 后写入 `~/.ssh/config` 的 `Host win-lan`（带 `ControlMaster auto` 复用与专用密钥 `~/.ssh/id_ed25519_win_butler`）：

```bash
python3 - << 'PY'
import json, os, re

with open("/tmp/mac-win-butler-handshake.json", "r", encoding="utf-8") as f:
    data = json.load(f)

win_user = str(data["win_user"]).strip()
ips = [str(ip).strip() for ip in data.get("lan_ips", []) if str(ip).strip()]
if not ips:
    raise RuntimeError("回调中未包含有效的局域网 IP，请检查 Windows 物理网卡连接")
win_ip = ips[0]

cfg_path = os.path.expanduser("~/.ssh/config")
os.makedirs(os.path.dirname(cfg_path), mode=0o700, exist_ok=True)
block = f"""# Mac 管理 Windows 局域网管家入口
Host win-lan
    HostName {win_ip}
    User {win_user}
    Port 22
    IdentityFile ~/.ssh/id_ed25519_win_butler
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
    ControlMaster auto
    ControlPath ~/.ssh/cm/%r@%h:%p
    ControlPersist 10m
"""

existing = open(cfg_path, "r", encoding="utf-8").read() if os.path.exists(cfg_path) else ""
pattern = r"(?ms)^# Mac 管理 Windows 局域网管家入口\nHost win-lan\n.*?(?=^\S|\Z)|^Host win-lan\n.*?(?=^\S|\Z)"
if re.search(pattern, existing):
    updated = re.sub(pattern, block.rstrip() + "\n", existing, count=1)
else:
    updated = existing.rstrip() + ("\n\n" if existing.strip() else "") + block

with open(cfg_path, "w", encoding="utf-8") as f:
    f.write(updated)
os.chmod(cfg_path, 0o600)
print(f"已更新 ~/.ssh/config -> win-lan ({win_user}@{win_ip})")
PY
```

清理临时回调日志文件：

```bash
rm -f /tmp/mac-win-butler-handshake.json /tmp/mac-butler-bootstrap.log
```

---

## 步骤 5：免密 SSH 与 UTF-8 通道验收

```bash
ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=5 win-lan hostname | tr -d '\r'
```

再验一次 UTF-8 Base64 中文输出：

```bash
PS_B64=$(python3 -c 'import base64; s="[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; Write-Output \"SSH与中文通道正常\""; print(base64.b64encode(s.encode("utf-16-le")).decode())')
ssh -o BatchMode=yes win-lan "powershell -NoProfile -EncodedCommand $PS_B64" | tr -d '\r'
```

验收通过后，立刻自动进入 [02-deskflow-kvm-clipboard.md](./02-deskflow-kvm-clipboard.md) 完成 Windows 端 Deskflow 全自动安装。

---

## 降级兜底方案（仅当引导 HTTP 不通时使用）

极少数环境（例如 Mac 开启了「阻止所有传入连接」防火墙，或路由器开启了 Wi-Fi AP 隔离导致 Windows 无法访问 Mac 端口 `18922`）会导致 `irm http://...` 报超时。此时先停止后台 HTTP 进程，改走**离线无 HTTP 降级流程**：
1. 优先确认是否开了 Mac 代理软件 TUN 模式下阻挡局域网，或临时改用离线自包含命令；
2. 将 `./scripts/win-enable-ssh.ps1` 的关键逻辑与公钥 `~/.ssh/id_ed25519_win_butler.pub` 拼成独立脚本发给用户，在 Windows 管理员 PowerShell 粘贴执行（或复制脚本文件后运行 `powershell -ExecutionPolicy Bypass -File .\win-enable-ssh.ps1 -AutoElevate -PublicKey "<公钥>"`）；
3. 请用户把终端最后输出的三行（`WIN_USER`、`HOSTNAME`、`WIN_LAN_IPS`）贴回对话，Mac 写入 `~/.ssh/config` 并执行步骤 5 验收。
