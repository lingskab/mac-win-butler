#!/usr/bin/env bash
# Mac 侧前置准备脚本：
# 1) 优先通过 Homebrew（无则走 GitHub Releases）在 Mac 安装 Deskflow
# 2) 顺手预下载 Windows x64 版 Deskflow 安装包到本地缓存，待 SSH 通后直接局域网传输静默安装

set -u

CACHE_DIR="${HOME}/.cache/mac-win-butler"
mkdir -p "$CACHE_DIR"

MAC_DESKFLOW_READY="false"
WIN_DESKFLOW_INSTALLER="NONE"
MOUNT_POINT=""

cleanup() {
  if [ -n "$MOUNT_POINT" ] && [ -d "$MOUNT_POINT" ]; then
    hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || true
  fi
}
trap cleanup EXIT

echo "=== [1/2] 获取 Deskflow 最新发布信息 ==="
RELEASE_JSON=$(curl -fsSL --connect-timeout 8 --max-time 25 \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/deskflow/deskflow/releases/latest" 2>/dev/null || true)

read_release_assets() {
  python3 - "$1" << 'PY'
import sys, json, platform

mode = sys.argv[1]
raw = sys.stdin.read().strip()
if not raw:
    sys.exit(0)
data = json.loads(raw)
assets = data.get("assets", [])

def pick_mac():
    arch = platform.machine().lower()
    is_arm = arch in ("arm64", "aarch64")
    cands = []
    for a in assets:
        name = a.get("name", "").lower()
        url = a.get("browser_download_url", "")
        if not name.endswith(".dmg"):
            continue
        if any(bad in name for bad in (".sha", ".sig", ".asc")):
            continue
        score = 0
        if is_arm and any(k in name for k in ("arm64", "aarch64", "apple-silicon", "silicon")):
            score += 10
        elif not is_arm and any(k in name for k in ("x86_64", "amd64", "intel", "x64")):
            score += 10
        elif "universal" in name:
            score += 5
        cands.append((score, name, url, a.get("name", "")))
    if not cands:
        return None
    cands.sort(key=lambda x: x[0], reverse=True)
    return cands[0][3], cands[0][2]

def pick_win():
    cands = []
    for a in assets:
        name = a.get("name", "").lower()
        url = a.get("browser_download_url", "")
        if not (name.endswith(".msi") or name.endswith(".exe")):
            continue
        if any(bad in name for bad in (".sha", ".sig", ".asc", "pdb", "debug")):
            continue
        if not any(k in name for k in ("win", "windows", "x64", "amd64")):
            if not name.endswith(".msi"):
                continue
        if "arm64" in name or "aarch64" in name:
            continue
        score = 0
        if name.endswith(".msi"):
            score += 20
        if any(k in name for k in ("x64", "amd64", "x86_64", "win64")):
            score += 10
        if "win" in name:
            score += 5
        cands.append((score, name, url, a.get("name", "")))
    if not cands:
        return None
    cands.sort(key=lambda x: x[0], reverse=True)
    return cands[0][3], cands[0][2]

res = pick_mac() if mode == "mac" else pick_win()
if res:
    print(res[0])
    print(res[1])
PY
}

echo "=== [2/2] 准备 Mac 端 Deskflow 与 Windows 离线安装包 ==="

# 1. Mac 安装 Deskflow
if [ -d "/Applications/Deskflow.app" ]; then
  echo "[PASS] Mac 已安装 /Applications/Deskflow.app"
  MAC_DESKFLOW_READY="true"
else
  if command -v brew >/dev/null 2>&1; then
    echo "尝试通过 Homebrew 安装 Deskflow..."
    if brew install --cask deskflow; then
      [ -d "/Applications/Deskflow.app" ] && MAC_DESKFLOW_READY="true"
    else
      echo "[WARN] Homebrew 安装 Deskflow 未成功，尝试 GitHub Releases 下载..."
    fi
  fi

  if [ "$MAC_DESKFLOW_READY" != "true" ] && [ -n "$RELEASE_JSON" ]; then
    MAC_INFO=$(printf '%s' "$RELEASE_JSON" | read_release_assets mac || true)
    MAC_NAME=$(printf '%s\n' "$MAC_INFO" | sed -n '1p')
    MAC_URL=$(printf '%s\n' "$MAC_INFO" | sed -n '2p')
    if [ -n "$MAC_URL" ] && [ -n "$MAC_NAME" ]; then
      DMG_PATH="${CACHE_DIR}/${MAC_NAME}"
      if [ ! -s "$DMG_PATH" ] || [ "$(wc -c < "$DMG_PATH")" -lt 1048576 ]; then
        echo "正在从 GitHub 下载 Mac 安装包: $MAC_NAME"
        curl -fSL --connect-timeout 10 --max-time 180 -o "${DMG_PATH}.tmp" "$MAC_URL" && mv "${DMG_PATH}.tmp" "$DMG_PATH" || rm -f "${DMG_PATH}.tmp"
      else
        echo "命中本地缓存的 Mac 安装包: $DMG_PATH"
      fi
      if [ -s "$DMG_PATH" ]; then
        ATTACH_OUT=$(hdiutil attach -nobrowse -readonly "$DMG_PATH" 2>/dev/null || true)
        MOUNT_POINT=$(printf '%s\n' "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')
        if [ -n "$MOUNT_POINT" ] && [ -d "$MOUNT_POINT" ]; then
          APP_SRC=$(find "$MOUNT_POINT" -maxdepth 2 -name "*.app" -print -quit)
          if [ -n "$APP_SRC" ]; then
            echo "正在拷贝 $(basename "$APP_SRC") 至 /Applications/..."
            rm -rf "/Applications/$(basename "$APP_SRC")"
            cp -R "$APP_SRC" "/Applications/"
            [ -d "/Applications/Deskflow.app" ] && MAC_DESKFLOW_READY="true"
          fi
        fi
        cleanup
        MOUNT_POINT=""
      fi
    fi
  fi
fi

# 2. 预下载 Windows 版 Deskflow 安装包（如果缓存中已有同类型包先复用）
EXISTING_WIN=$(ls -t "${CACHE_DIR}"/deskflow*.msi "${CACHE_DIR}"/Deskflow*.msi "${CACHE_DIR}"/deskflow*.exe "${CACHE_DIR}"/Deskflow*.exe 2>/dev/null | head -n 1 || true)
if [ -n "$EXISTING_WIN" ] && [ -s "$EXISTING_WIN" ] && [ "$(wc -c < "$EXISTING_WIN")" -ge 1048576 ]; then
  echo "命中本地缓存的 Windows 安装包: $EXISTING_WIN"
  WIN_DESKFLOW_INSTALLER="$EXISTING_WIN"
elif [ -n "$RELEASE_JSON" ]; then
  WIN_INFO=$(printf '%s' "$RELEASE_JSON" | read_release_assets win || true)
  WIN_NAME=$(printf '%s\n' "$WIN_INFO" | sed -n '1p')
  WIN_URL=$(printf '%s\n' "$WIN_INFO" | sed -n '2p')
  if [ -n "$WIN_URL" ] && [ -n "$WIN_NAME" ]; then
    WIN_PATH="${CACHE_DIR}/${WIN_NAME}"
    echo "正在从 GitHub 预下载 Windows 安装包: $WIN_NAME"
    if curl -fSL --connect-timeout 10 --max-time 180 -o "${WIN_PATH}.tmp" "$WIN_URL"; then
      mv "${WIN_PATH}.tmp" "$WIN_PATH"
      WIN_DESKFLOW_INSTALLER="$WIN_PATH"
    else
      rm -f "${WIN_PATH}.tmp"
      echo "[WARN] 预下载 Windows 安装包失败，后续可在 SSH 建联后由 Windows winget 或手动安装。"
    fi
  fi
else
  echo "[WARN] 无法访问 GitHub Releases API，若无缓存包后续可降级为 winget 或手动下载。"
fi

echo ""
echo "MAC_DESKFLOW_READY=$MAC_DESKFLOW_READY"
echo "WIN_DESKFLOW_INSTALLER=$WIN_DESKFLOW_INSTALLER"
