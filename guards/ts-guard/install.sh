#!/bin/bash
# install.sh —— 安装 ts-guard（Tailscale / ZeroTier 与企业 VPN 互斥守卫），全程无需 sudo
set -eu

SRC=$(cd "$(dirname "$0")" && pwd -P)
DEST="$HOME/Library/Application Support/ts-guard"
LABEL="local.proxy.ts-guard"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
UID_N=$(id -u)

mkdir -p "$DEST/bin" "$HOME/Library/Logs/ts-guard" "$HOME/Library/LaunchAgents"
cp "$SRC/bin/ts-state" "$SRC/bin/ts-guard" "$DEST/bin/"
chmod +x "$DEST/bin/"*

if [ ! -f "$DEST/config.conf" ]; then
  cp "$SRC/config/config.example.conf" "$DEST/config.conf"
  echo "已写入默认配置：$DEST/config.conf"
else
  echo "保留既有配置：$DEST/config.conf"
fi

for key in INTERVAL AUTO_UP OFFLINE_CONFIRM LOG_STALE_HOURS TS_BIN ZT_GUARD ZT_CTL CORP_DNS_ROUTES HOME_PREFIXES CORP_EXTRA_PREFIXES; do
  if ! grep -qE "^${key}=" "$DEST/config.conf" 2>/dev/null; then
    grep -E "^${key}=" "$SRC/config/config.example.conf" >> "$DEST/config.conf"
    echo "已补充配置项：$key"
  fi
done

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>${DEST}/bin/ts-guard</string>
        <string>--loop</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>ProcessType</key>
    <string>Background</string>
    <key>StandardOutPath</key>
    <string>${HOME}/Library/Logs/ts-guard/launchd.log</string>
    <key>StandardErrorPath</key>
    <string>${HOME}/Library/Logs/ts-guard/launchd.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/${UID_N}/${LABEL}" 2>/dev/null || true
launchctl bootstrap "gui/${UID_N}" "$PLIST"
launchctl enable "gui/${UID_N}/${LABEL}" 2>/dev/null || true

echo "✓ 已安装并启动：${LABEL}"
echo
echo "验证："
echo "  \"$DEST/bin/ts-guard\" --status"
echo "  tail -f \"$HOME/Library/Logs/ts-guard/guard.log\""
